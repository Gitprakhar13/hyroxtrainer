"""Plan generation in four layers (architecture doc, "Plan generation"):
targets, skeleton (rules), personalise (AI, optional), validate (rules).
The user always gets a valid plan: if the AI step fails validation after
the allowed retries, the template plan is used."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol

from .config import DEFAULT_CONFIG, ENGINE_VERSION, RuleConfig
from .model import Phase, Week, to_jsonable
from .prediction import Prediction, predict, suggested_finish_time
from .skeleton import PlanRequest, Skeleton, build_skeleton
from .targets import SegmentTargets, segment_targets
from .templates import build_weeks
from .validator import Violation, comparable_previous, validate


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

    @property
    def phases(self) -> tuple[Phase, ...]:
        return self.skeleton.phases

    def to_dict(self) -> dict:
        return {
            "engine_version": ENGINE_VERSION,
            "rules_version": self.rules_version,
            "generator": self.generator,
            "model_version": self.model_version,
            "goal_seconds": self.goal_seconds,
            "start_date": self.skeleton.start_date.isoformat(),
            "end_date": self.weeks[-1].sessions[-1].scheduled_on.isoformat() if self.weeks[-1].sessions
                        else self.skeleton.start_date.isoformat(),
            "targets": self.targets.to_dict() if self.targets else None,
            "prediction": self.prediction.to_dict() if self.prediction else None,
            "phases": to_jsonable(list(self.skeleton.phases)),
            "weeks": to_jsonable(self.weeks),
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
        limit = prev.planned_load * (1 + cap)
        guard = 0
        while week.planned_load > limit and guard < 50:
            guard += 1
            trimmable = sorted((s for s in week.sessions if s.target_minutes > 25),
                               key=lambda s: (s.is_key, -s.target_minutes))
            if not trimmable:
                break
            trimmable[0].target_minutes -= 5


def resolve_goal(req: PlanRequest, config: RuleConfig = DEFAULT_CONFIG) -> int | None:
    """Target goals use the athlete's time; a Finisher with no time gets one
    suggested from benchmarks (or none, if there are no benchmarks yet)."""
    if req.goal_seconds is not None:
        return req.goal_seconds
    return suggested_finish_time(req.benchmarks, req.tier, config)


def generate_plan(req: PlanRequest, personalizer: Personalizer | None = None,
                  config: RuleConfig = DEFAULT_CONFIG) -> GeneratedPlan:
    goal = resolve_goal(req, config)
    targets = segment_targets(goal, req.tier, req.past_splits, config) if goal else None
    prediction = predict(req.benchmarks, req.tier, targets, req.past_splits, config)
    sk = build_skeleton(req, config)

    template = build_weeks(req, sk, targets, config)
    enforce_load_cap(req, template, config)
    template_errors = validate(req, template, config)
    if template_errors:
        # The template must always be valid; this is a bug, not user error.
        raise PlanValidationError(f"template plan failed validation: {template_errors}")

    attempts: list[dict] = []
    if personalizer is not None:
        errors: list[Violation] = []
        for attempt in range(1, config.max_ai_retries + 2):
            try:
                candidate = personalizer.personalize(req, targets, template, errors)
            except Exception as exc:  # provider outage, bad JSON, timeout
                attempts.append({"attempt": attempt, "ok": False, "error": type(exc).__name__})
                continue
            errors = validate(req, candidate, config)
            attempts.append({"attempt": attempt, "ok": not errors,
                             "violations": [e.to_dict() for e in errors]})
            if not errors:
                return GeneratedPlan(req, targets, prediction, goal, sk, candidate,
                                     f"ai:{personalizer.name}", personalizer.model_version,
                                     config.version, attempts)

    return GeneratedPlan(req, targets, prediction, goal, sk, template, "template", None,
                         config.version, attempts)
