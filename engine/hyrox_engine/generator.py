"""Plan generation in four layers (architecture doc, "Plan generation"):
targets, skeleton (rules), personalise (AI, optional), validate (rules).
The user always gets a valid plan: if the AI step fails validation after
the allowed retries, the template plan is used."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol

from .config import DEFAULT_CONFIG, ENGINE_VERSION, RuleConfig
from .model import Phase, Session, Week, to_jsonable
from .prediction import Prediction, predict, suggested_finish_time
from .skeleton import PlanRequest, Skeleton, build_skeleton
from .targets import SegmentTargets, segment_targets
from .templates import build_weeks
from .validator import Violation, comparable_previous, validate
from .warmup import warmup_sessions


class PlanValidationError(ValueError):
    """The rule-built plan broke its own guardrails. Retrying gives the same
    plan, so the worker treats this as permanent (it is a ValueError)."""


class Personalizer(Protocol):
    """The AI step. Gets the template plan and any validator errors from the
    previous attempt, returns a revised list of weeks (same dates and session
    slots). Implemented in a later PR with the Claude API."""

    name: str
    model_version: str

    def personalize(self, req: PlanRequest, targets: SegmentTargets | None,
                    weeks: list[Week], errors: list[Violation]) -> list[Week]: ...


@dataclass
class GeneratedPlan:
    request: PlanRequest
    targets: SegmentTargets | None
    prediction: Prediction | None
    goal_seconds: int | None
    skeleton: Skeleton
    weeks: list[Week]
    generator: str  # template | ai:<name>
    model_version: str | None
    rules_version: str
    attempts: list[dict] = field(default_factory=list)
    # Easy days before the first Monday; stored with week 1 (see warmup.py).
    warmup: list[Session] = field(default_factory=list)

    @property
    def phases(self) -> tuple[Phase, ...]:
        return self.skeleton.phases

    def weeks_with_warmup(self) -> list[Week]:
        """The weeks as stored: warm-up sessions lead week 1."""
        if not self.warmup or not self.weeks:
            return self.weeks
        first = self.weeks[0]
        return [Week(first.number, first.start_date, first.phase, first.is_deload,
                     list(self.warmup) + list(first.sessions))] + self.weeks[1:]

    def to_dict(self) -> dict:
        return {
            "engine_version": ENGINE_VERSION,
            "rules_version": self.rules_version,
            "generator": self.generator,
            "model_version": self.model_version,
            "goal_seconds": self.goal_seconds,
            "start_date": (self.warmup[0].scheduled_on if self.warmup else self.skeleton.start_date).isoformat(),
            "end_date": self.weeks[-1].sessions[-1].scheduled_on.isoformat() if self.weeks[-1].sessions
                        else self.skeleton.start_date.isoformat(),
            "targets": self.targets.to_dict() if self.targets else None,
            "prediction": self.prediction.to_dict() if self.prediction else None,
            "phases": to_jsonable(list(self.skeleton.phases)),
            "weeks": to_jsonable(self.weeks_with_warmup()),
            "attempts": self.attempts,
        }


def enforce_load_cap(req: PlanRequest, weeks: list[Week], config: RuleConfig = DEFAULT_CONFIG) -> None:
    """Rounding can nudge a week over the S3 cap; trim non-key sessions by
    5 minutes at a time until it fits."""
    cap = config.tier(req.tier).max_weekly_load_increase
    taper = {w.number for w in weeks if w.phase == "taper"}
    for i, week in enumerate(weeks):
        if week.is_deload or week.number in taper:
            continue
        prev = comparable_previous(weeks, i, taper)
        if not prev:
            continue
        limit = max(prev.planned_load * (1 + cap), prev.planned_load + config.load_rise_floor)
        guard = 0
        while week.planned_load > limit and guard < 50:
            guard += 1
            trimmable = sorted((s for s in week.sessions if s.target_minutes > 20
                                and s.title != "Jog/walk intervals"),
                               key=lambda s: (s.is_key, s.target_minutes <= 25, -s.target_minutes))
            if not trimmable:
                break
            trimmable[0].target_minutes -= 5


def cap_run_rise(weeks: list[Week]) -> None:
    """Running time may rise only gradually week to week (validator
    run_time_rise); trim the longest run sessions by 5 minutes until it fits."""
    from .validator import RUN_RISE_MIN_MINUTES, RUN_RISE_SHARE, run_minutes
    taper = {w.number for w in weeks if w.phase == "taper"}
    for i, week in enumerate(weeks):
        if week.is_deload or week.number in taper:
            continue
        prev = comparable_previous(weeks, i, taper)
        if not prev:
            continue
        before = run_minutes(prev)
        limit = before + max(before * RUN_RISE_SHARE, RUN_RISE_MIN_MINUTES)
        guard = 0
        while run_minutes(week) > limit and guard < 100:
            guard += 1
            runs = sorted((s for s in week.sessions if s.kind == "run" and s.target_minutes > 15
                           and s.title != "Jog/walk intervals"), key=lambda s: -s.target_minutes)
            if not runs:
                break
            _shorten(runs[0], 5)


def _shorten(s, minutes: int) -> None:
    """Shorten a session and its single continuous run step to match."""
    s.target_minutes -= minutes
    timed = [b for b in s.blocks if b.exercise_id == "run" and b.duration_s and not b.sets]
    if len(s.blocks) == 1 and timed:
        timed[0].duration_s = s.target_minutes * 60
    elif len(s.blocks) == 1 and s.blocks[0].distance_m and s.blocks[0].target_pace_s_km:
        b = s.blocks[0]
        b.distance_m = max(1000, round(s.target_minutes * 60 / b.target_pace_s_km * 10) * 100)


def lighten_recovery_weeks(weeks: list[Week]) -> None:
    """Deload and taper weeks must be lighter than the week they follow.
    Fixed parts of the progression (jog/walk minutes) can leave one that is
    not; trim its longest sessions by 5 minutes until it is."""
    taper = {w.number for w in weeks if w.phase == "taper"}
    for i, week in enumerate(weeks):
        if week.number in taper:
            ref = weeks[i - 1] if i > 0 else None
        elif week.is_deload:
            ref = comparable_previous(weeks, i, taper)
        else:
            continue
        if ref is None:
            continue
        guard = 0
        while week.planned_load >= ref.planned_load and guard < 100:
            guard += 1
            # Jog/walk sessions last: their minutes match their steps.
            trimmable = sorted((s for s in week.sessions if s.target_minutes > 20),
                               key=lambda s: (s.title == "Jog/walk intervals", -s.load))
            if not trimmable:
                break
            trimmable[0].target_minutes -= 5


def repair(req: PlanRequest, weeks: list[Week], config: RuleConfig = DEFAULT_CONFIG) -> None:
    """Deterministic trims for the week-to-week rules. Each trim can shift
    the reference for later weeks, so run them until nothing changes."""
    for _ in range(5):
        before = [(s.target_minutes) for w in weeks for s in w.sessions]
        enforce_load_cap(req, weeks, config)
        cap_run_rise(weeks)
        lighten_recovery_weeks(weeks)
        if before == [(s.target_minutes) for w in weeks for s in w.sessions]:
            break
    from .templates import fit_steps
    for w in weeks:
        for s in w.sessions:
            fit_steps(s)


# Checks that make a plan read worse but are not unsafe: an AI plan with
# only these is kept (and recorded), not thrown away for the rule plan.
SOFT_CODES = frozenset({"steps_dont_add_up"})


def _fit_ai_steps(s) -> None:
    """A single non-stop run whose length is off gets the session's length."""
    runs = [b for b in s.blocks if b.exercise_id == "run"]
    if s.kind == "run" and len(runs) == 1 and len(s.blocks) == 1 and not runs[0].sets and runs[0].duration_s:
        runs[0].duration_s = s.target_minutes * 60


def resolve_goal(req: PlanRequest, config: RuleConfig = DEFAULT_CONFIG) -> int | None:
    """Target goals use the athlete's time; a Finisher with no time gets one
    suggested from benchmarks (or none, if there are no benchmarks yet)."""
    if req.goal_seconds is not None:
        return req.goal_seconds
    return suggested_finish_time(req.benchmarks, req.tier, config)


def generate_plan(req: PlanRequest, personalizer: Personalizer | None = None,
                  config: RuleConfig = DEFAULT_CONFIG, done: list[Week] | None = None) -> GeneratedPlan:
    """done: for a rebuild, the plan's weeks that already happened. The AI
    writes only the weeks after them, and only those are checked."""
    goal = resolve_goal(req, config)
    targets = segment_targets(goal, req.tier, req.past_splits, config) if goal else None
    prediction = predict(req.benchmarks, req.tier, targets, req.past_splits, config)
    sk = build_skeleton(req, config)
    warmup = warmup_sessions(req, sk.start_date)

    template = build_weeks(req, sk, targets, config)
    repair(req, template, config)
    template_errors = validate(req, template, config)
    if template_errors:
        # The template must always be valid; this is a bug, not user error.
        raise PlanValidationError(f"template plan failed validation: {template_errors}")

    attempts: list[dict] = []
    first_open = len(done or []) + 1
    frame = list(done or []) + [w for w in template if w.number >= first_open]
    if personalizer is not None:
        errors: list[Violation] = []
        for attempt in range(1, config.max_ai_retries + 2):
            try:
                candidate = personalizer.personalize(req, targets, frame, errors)
            except Exception as exc:  # provider outage, bad JSON, timeout
                attempts.append({"attempt": attempt, "ok": False, "error": type(exc).__name__,
                                 "detail": str(exc)[:300]})
                continue
            found = [e for e in validate(req, candidate, config, strict=True)
                     if e.week is None or e.week >= first_open]
            errors = [e for e in found if e.code not in SOFT_CODES]
            warnings = [e for e in found if e.code in SOFT_CODES]
            attempts.append({"attempt": attempt, "ok": not errors,
                             "violations": [e.to_dict() for e in errors][:40],
                             "warnings": [e.to_dict() for e in warnings][:20]})
            if not errors:
                for s in (s for w in candidate for s in w.sessions):
                    _fit_ai_steps(s)
                return GeneratedPlan(req, targets, prediction, goal, sk, candidate,
                                     f"ai:{personalizer.name}", personalizer.model_version,
                                     config.version, attempts, warmup)

    return GeneratedPlan(req, targets, prediction, goal, sk, template, "template", None,
                         config.version, attempts, warmup)
