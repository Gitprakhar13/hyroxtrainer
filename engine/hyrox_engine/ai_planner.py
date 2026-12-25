"""Gemini writes the plan; the rules check it (architecture doc, "Plan
generation"; Prakhar 2026-11-28: the AI coach authors plans and changes).

Two steps, so a long plan stays coherent and fast:

1. Outline: one call writes every week's focus and sessions (date, type,
   minutes, effort). Deterministic trims (generator.repair) and the
   guardrails run on the outline before anything else.
2. Detail: four weeks per call, all calls at once, each writing the
   sessions' descriptions and steps for the outline's sessions. Type,
   minutes and effort always come from the outline, so the week-to-week
   rules checked in step 1 still hold.

The result fills the same Week > Session > Block records the app already
shows: the description goes in `rationale`, steps are blocks. The generator
validates the whole plan; anything that still breaks a rule comes back here
with the problems listed, and only the affected part is rewritten. Weeks
that were written well are kept, also when another call fails.

A rebuild partway through a plan writes only the weeks ahead: the weeks that
already happened are the starting point, not something to pay for again.
"""

from __future__ import annotations

import json
import re
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field, replace
from datetime import date, timedelta

from .config import DEFAULT_CONFIG, RuleConfig
from .exercises import CATALOG
from .model import SESSION_KINDS, Block, Session, Week
from .progression import (EARLY_STATION_LOAD, EASY_START_MAX_RPE, EASY_START_WEEKS, HARD_RUNNING_FROM,
                          HEAVY_LIFTS, HEAVY_LIFTS_FROM, station_load_share)
from .race import STATIONS, station_weights
from .skeleton import FIRST_WEEKS_MAX_RUN_S, PlanRequest, has_pace_basis, running_level
from .targets import SegmentTargets
from .templates import DAY_SLOTS, Allowed
from .validator import LOADED_STATIONS, RUN_RISE_MIN_MINUTES, RUN_RISE_SHARE, Violation, run_minutes, validate

PROMPT_VERSION = "planner-2026-12-25"
CHUNK_WEEKS = 4
# Violations that come from the outline (minutes, effort, which sessions):
# fixing them means rewriting the outline, not only the steps.
OUTLINE_CODES = {"load_rise", "taper_not_lighter", "deload_not_lighter", "too_many_sessions",
                 "session_too_long", "after_race", "strength_with_hard_run", "two_sessions_one_day",
                 "run_time_rise", "hard_running_too_soon", "intensity_cap", "too_hard_too_soon"}
SESSION_TYPES = [t for t in SESSION_KINDS if t != "rest"]
DAY_NAMES = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")


# --- Schemas (Vertex AI responseSchema, an OpenAPI subset) -------------------

def _int(desc: str, nullable: bool = False) -> dict:
    d = {"type": "INTEGER", "description": desc}
    if nullable:
        d["nullable"] = True
    return d


def outline_schema() -> dict:
    session = {
        "type": "OBJECT",
        "properties": {
            "date": {"type": "STRING", "description": "YYYY-MM-DD, inside this week"},
            "type": {"type": "STRING", "enum": SESSION_TYPES},
            "title": {"type": "STRING", "description": "Short, plain title, e.g. 'Jog/walk intervals'"},
            "minutes": _int("Total session length in minutes, warm-up and cool-down included"),
            "rpe": _int("Target effort for the session, 1 to 10"),
            "is_key": {"type": "BOOLEAN", "description": "A session not to skip this week"},
        },
        "required": ["date", "type", "title", "minutes", "rpe", "is_key"],
        "propertyOrdering": ["date", "type", "title", "minutes", "rpe", "is_key"],
    }
    week = {
        "type": "OBJECT",
        "properties": {
            "number": _int("Week number"),
            "focus": {"type": "STRING", "description": "One sentence: the point of this week"},
            "sessions": {"type": "ARRAY", "items": session},
        },
        "required": ["number", "focus", "sessions"],
        "propertyOrdering": ["number", "focus", "sessions"],
    }
    return {"type": "OBJECT", "properties": {"weeks": {"type": "ARRAY", "items": week}}, "required": ["weeks"]}


def detail_schema(exercise_ids: list[str]) -> dict:
    block = {
        "type": "OBJECT",
        "properties": {
            "exercise_id": {"type": "STRING", "enum": exercise_ids, "nullable": True,
                            "description": "From the exercise list; mobility for drills and stretching, null for walking or rest"},
            "label": {"type": "STRING", "description": "What the athlete sees, e.g. 'Jog' or 'Goblet squat'"},
            "sets": _int("Rounds or sets; null for a single piece", True),
            "reps": _int("Reps per set; for one-sided exercises, the reps for each side", True),
            "distance_m": _int("Metres per piece", True),
            "duration_s": _int("Seconds per piece", True),
            "load_kg": {"type": "NUMBER", "nullable": True, "description": "Kilograms, only when known"},
            "target_pace_s_km": _int("Seconds per km; only when the athlete has a pace basis", True),
            "target_rpe": _int("Effort 1 to 10", True),
            "notes": {"type": "STRING", "nullable": True,
                      "description": "Rest between pieces, then one thing to do, e.g. 'Walk 90 seconds after each jog.' "
                                     "or 'Rest 60 seconds. Lower for three seconds.' Never only a result or a focus."},
        },
        "required": ["exercise_id", "label"],
        "propertyOrdering": ["exercise_id", "label", "sets", "reps", "distance_m", "duration_s", "load_kg",
                             "target_pace_s_km", "target_rpe", "notes"],
    }
    session = {
        "type": "OBJECT",
        "properties": {
            "date": {"type": "STRING", "description": "YYYY-MM-DD, same as the outline"},
            "title": {"type": "STRING"},
            "description": {"type": "STRING",
                            "description": "2 to 4 sentences: what to do, how it should feel, why it matters now"},
            "blocks": {"type": "ARRAY", "items": block},
        },
        "required": ["date", "title", "description", "blocks"],
        "propertyOrdering": ["date", "title", "description", "blocks"],
    }
    return {"type": "OBJECT", "properties": {"sessions": {"type": "ARRAY", "items": session}},
            "required": ["sessions"]}


# --- Prompts ----------------------------------------------------------------

SYSTEM = """You are an experienced Hyrox coach writing a personal training plan in an app.
Hyrox is 8 rounds of 1 km running plus one station each: SkiErg 1000 m, sled push 50 m,
sled pull 50 m, burpee broad jumps 80 m, row 1000 m, farmers carry 200 m, sandbag lunges
100 m, wall balls 100 reps. Half the race is running, so running ability matters most.

How you coach:
- Start where the athlete is today, not where they will be. A beginner who can't run
  20 minutes starts with jog/walk intervals (for example 8 rounds of 1 minute jog and 90 seconds walk)
  and builds to non-stop running over weeks. Never give a beginner a long non-stop run early.
- Build gradually: weekly running time rises at most about 15%, hard sessions come only
  once the base is there, every 4th week is lighter, the last 1 to 2 weeks taper.
- Be holistic: weak stations get supporting strength, core and grip work, not only more
  of the station. Beginners learn movements with moderate loads before heavy barbell lifts.
- Injuries mean "train around it": lower impact, gentler progressions, swap painful moves.
  Sore knees do not mean no running; they mean shorter runs, softer ground, no jumping.
- Without a 5K time, time goal or race splits, prescribe effort (RPE and the talk test),
  never paces.
- Mobility and stretching are part of training: cool-downs end with a few minutes of
  stretching for the muscles just worked (hips, hamstrings, calves, upper back), and a
  recovery session can be mostly mobility.
- Write for the athlete: plain, warm, specific. Every session gets a description of what to
  do, how it should feel and why it matters at this point in the plan.
- Notes tell the athlete what to do, with a verb they can act on: "Push your knees out as you
  stand up", never a result or a vague focus such as "focus on core stability", "activate your
  glutes" or "work on balance". The app adds the how-to for each exercise and the exact
  moves for warm-ups and stretching.
- Athlete-facing text (titles, descriptions, notes) uses no short forms or jargon: never
  write RPE, HR, HRV, bpm, EMOM or AMRAP. Say "easy effort, 4 out of 10", "heart rate",
  "90 seconds" or "every minute on the minute" instead. Effort goes in target_rpe as a number.
- Follow the hard rules you are given exactly. The plan is checked by software and
  rejected if any rule is broken.
"""


def _station_lines(req: PlanRequest) -> str:
    w = station_weights(req.division, req.weight_class)
    return (f"Race weights ({req.division} {req.weight_class}): sled push {w['sled_push']} kg and sled pull "
            f"{w['sled_pull']} kg including the sled, farmers carry {w['farmers_carry']} kg per hand, sandbag "
            f"{w['sandbag_lunges']} kg, wall ball {w['wall_balls'][0]} kg to {w['wall_balls'][1]} m.")


def hard_rules(req: PlanRequest, weeks: list[Week], config: RuleConfig) -> str:
    level = running_level(req)
    days = req.days_per_week or config.tier(req.tier).default_days_per_week
    cap = config.tier(req.tier).max_weekly_load_increase
    allowed = Allowed(req.constraints)
    avoid = sorted(e for e in CATALOG if not allowed.ok(e))
    deloads = [w.number for w in weeks if w.is_deload]
    taper = [w.number for w in weeks if w.phase == "taper"]
    lines = [
        f"- At most {days} sessions a week, at most one per day, each at most {req.max_session_minutes} minutes.",
        f"- Session load = minutes x RPE. A normal week's total load may rise at most {cap:.0%} over the last "
        f"normal week (or {config.load_rise_floor} points, whichever is more).",
        f"- Running time (minutes of run sessions) may rise at most {RUN_RISE_SHARE:.0%} a week "
        f"(or {RUN_RISE_MIN_MINUTES} min, whichever is more) over the last normal week.",
        f"- Lighter weeks (lower total load than the last normal week): {deloads or 'none'}.",
        f"- Taper weeks (each lighter than the week before): {taper or 'none'}.",
        "- Strength and hard running (intervals, tempo, compromised_run, hyrox_sim) never on the same day.",
        f"- This athlete's running level is {level}.",
    ]
    if weeks and req.start_date < weeks[0].start_date:
        lines.append(f"- The app gives easy warm-up days (walks, mobility and stretching) from "
                     f"{req.start_date.isoformat()} until week 1. Schedule nothing before week 1's Monday "
                     f"{weeks[0].start_date.isoformat()}, and keep week 1 a gentle start.")
    max_run = FIRST_WEEKS_MAX_RUN_S[level]
    if max_run:
        lines.append(f"- In weeks 1 and 2 no single run piece longer than {max_run // 60} min.")
    if EASY_START_WEEKS[level]:
        lines.append(f"- Weeks 1 to {EASY_START_WEEKS[level]}: nothing above RPE {EASY_START_MAX_RPE}.")
    if HARD_RUNNING_FROM[level] > 1:
        lines.append(f"- No intervals, tempo, compromised_run or hyrox_sim before week {HARD_RUNNING_FROM[level]}.")
    if HEAVY_LIFTS_FROM[level] > 1:
        lines.append(f"- No {', '.join(sorted(HEAVY_LIFTS))} before week {HEAVY_LIFTS_FROM[level]}.")
    share = EARLY_STATION_LOAD[level]
    if share < 1:
        lines.append(f"- Sleds, carries and sandbag at most {share:.0%} of race weight until the last third "
                     f"of the plan (after week {len(weeks) * 2 // 3}).")
    if req.constraints.intensity_cap:
        lines.append(f"- Nothing above RPE {req.constraints.intensity_cap} (medical limit).")
    if avoid:
        lines.append(f"- Never use these exercises (injuries): {', '.join(avoid)}.")
    if not has_pace_basis(req):
        lines.append("- No pace targets (target_pace_s_km stays null): effort only.")
    if req.race_date:
        lines.append(f"- Nothing on or after race day {req.race_date.isoformat()}.")
    lines.append("- Use the same exercise at most once per session (running, rowing, SkiErg, bike and mobility "
                 "may repeat as warm-up, main set and cool-down).")
    lines.append("- A session's steps add up to its minutes (within about 20%).")
    return "\n".join(lines)


def athlete_brief(req: PlanRequest, targets: SegmentTargets | None, context: dict | None) -> dict:
    """Everything the coach knows about the athlete: intake, goal, history
    and (with consent) health. No name, email or account id."""
    a = req.athlete
    brief: dict = {
        "goal": {"tier": req.tier, "type": req.goal_type, "goal_seconds": req.goal_seconds,
                 "race_date": req.race_date.isoformat() if req.race_date else None,
                 "format": req.format, "division": req.division, "category": req.weight_class},
        "schedule": {"days_per_week": req.days_per_week, "max_session_minutes": req.max_session_minutes},
        "about": {"experience": a.experience, "age": a.age, "height_cm": a.height_cm,
                  "weight_kg": a.weight_kg, "sex": a.sex},
        "running_level": running_level(req),
        "benchmarks": {"five_km_s": req.benchmarks.five_km_s, "one_km_s": req.benchmarks.one_km_s,
                       "stations_s": {STATIONS[k - 1].name: v for k, v in req.benchmarks.stations_s.items()}},
        "injuries_and_limits": {"sore_areas": sorted(req.constraints.avoid_body_areas),
                                "avoid_exercises": sorted(req.constraints.avoid_exercises),
                                "max_rpe": req.constraints.intensity_cap},
    }
    if req.format == "doubles":
        brief["goal"]["share_of_station_work"] = req.work_split
    if req.format == "relay":
        brief["goal"]["relay_rounds"] = list(req.relay_rounds)
    if req.past_splits:
        brief["last_race"] = {"runs_s": list(req.past_splits.runs),
                              "stations_s": {STATIONS[i].name: s for i, s in enumerate(req.past_splits.stations)},
                              "roxzone_s": req.past_splits.roxzone}
    if targets is not None:
        brief["race_targets"] = targets.to_dict()
    if context:
        brief.update(context)  # recent training and health, built by context.py
    return brief


def _frame(weeks: list[Week], req: PlanRequest, config: RuleConfig) -> list[dict]:
    """The calendar the rules fixed: week dates, phases, lighter weeks and
    the usual training days."""
    days = req.days_per_week or config.tier(req.tier).default_days_per_week
    out = []
    for w in weeks:
        usual = [w.start_date + timedelta(days=d) for d in DAY_SLOTS[days]]
        if req.race_date:
            usual = [d for d in usual if d < req.race_date]
        out.append({"week": w.number, "monday": w.start_date.isoformat(), "phase": w.phase,
                    "lighter_week": w.is_deload or w.phase == "taper",
                    "usual_days": [f"{DAY_NAMES[d.weekday()]} {d.isoformat()}" for d in usual]})
    return out


def _errors_text(errors: list[Violation]) -> str:
    return "\n".join(f"- week {e.week}: {e.message} ({e.code})" for e in errors)


# --- Mapping ------------------------------------------------------------------

def _clean_int(v, lo: int, hi: int) -> int | None:
    if v is None:
        return None
    try:
        v = int(round(float(v)))
    except (TypeError, ValueError):
        return None
    return v if lo <= v <= hi else None


def _day_in_week(day: date, week: Week, taken: set[date]) -> date | None:
    """A date Gemini put outside its week moves to the same weekday inside
    it, or to the first free day; None when the week is full."""
    start = week.start_date
    if start <= day < start + timedelta(days=7):
        return day
    options = [start + timedelta(days=day.weekday())] + [start + timedelta(days=i) for i in range(7)]
    return next((d for d in options if d not in taken), None)


def outline_to_weeks(data: dict, frame: list[Week], first_week: int = 1) -> list[Week]:
    """The answer on the plan's calendar. Weeks before first_week already
    happened and stay as they are in the frame."""
    by_number = {int(w.get("number", 0)): w for w in data.get("weeks") or []}
    weeks = []
    for fw in frame:
        if fw.number < first_week:
            weeks.append(fw)
            continue
        src = by_number.get(fw.number)
        if src is None:
            raise ValueError(f"outline is missing week {fw.number}")
        sessions = []
        rows = [(date.fromisoformat(s["date"]), s) for s in src.get("sessions") or []]
        taken = {d for d, _ in rows if fw.start_date <= d < fw.start_date + timedelta(days=7)}
        for asked, s in rows:
            day = _day_in_week(asked, fw, taken)
            if day is None:
                continue
            taken.add(day)
            if s["type"] not in SESSION_KINDS:
                raise ValueError(f"unknown session type {s['type']}")
            sessions.append(Session(day, s["type"], (s.get("title") or "").strip()[:60] or s["type"],
                                    _clean_int(s.get("minutes"), 5, 240) or 30,
                                    _clean_int(s.get("rpe"), 1, 10), "", [], bool(s.get("is_key"))))
        sessions.sort(key=lambda s: s.scheduled_on)
        weeks.append(Week(fw.number, fw.start_date, fw.phase, fw.is_deload, sessions))
    return weeks


def _block(d: dict) -> Block:
    ex = d.get("exercise_id")
    if ex is not None and ex not in CATALOG:
        ex = None
    load = d.get("load_kg")
    try:
        load = round(float(load), 1) if load is not None and float(load) > 0 else None
    except (TypeError, ValueError):
        load = None
    return Block(
        label=(d.get("label") or (CATALOG[ex].name if ex else "Step")).strip()[:80],
        exercise_id=ex,
        sets=_clean_int(d.get("sets"), 1, 50),
        reps=_clean_int(d.get("reps"), 1, 500),
        distance_m=_clean_int(d.get("distance_m"), 1, 50000),
        duration_s=_clean_int(d.get("duration_s"), 1, 4 * 3600),
        load_kg=load,
        target_pace_s_km=_clean_int(d.get("target_pace_s_km"), 120, 900),
        target_rpe=_clean_int(d.get("target_rpe"), 1, 10),
        notes=((d.get("notes") or "").strip()[:300] or None),
    )


def apply_details(weeks: list[Week], data: dict) -> None:
    """Fill the outline's sessions with titles, descriptions and steps. The
    outline keeps type, minutes and effort."""
    by_day = {}
    for s in data.get("sessions") or []:
        try:
            by_day[date.fromisoformat(s["date"])] = s
        except (KeyError, ValueError):
            continue
    for w in weeks:
        for s in w.sessions:
            d = by_day.get(s.scheduled_on)
            if d is None:
                continue
            s.title = (d.get("title") or s.title).strip()[:60]
            s.rationale = (d.get("description") or "").strip()[:1200]
            s.blocks = [_block(b) for b in d.get("blocks") or []]


def _states_load(s: Session, b: Block) -> bool:
    """Whether the words also name a weight, so the number can't change alone."""
    return any(re.search(r"\d\s*(kg|kilo)", t or "", re.IGNORECASE) for t in (s.title, s.rationale, b.label, b.notes))


def fit_limits(req: PlanRequest, weeks: list[Week]) -> None:
    """Bring step numbers just over a limit down to it, instead of paying
    Gemini to rewrite the week. Only numbers that never appear in words."""
    level = running_level(req)
    race = station_weights(req.division, req.weight_class)
    total = max((w.number for w in weeks), default=0)
    pace_ok = has_pace_basis(req)
    for w in weeks:
        share = station_load_share(level, w.number, total)
        for s in w.sessions:
            for b in s.blocks:
                if b.exercise_id in LOADED_STATIONS and b.load_kg is not None:
                    limit = race[b.exercise_id] * share
                    if b.load_kg > limit and not _states_load(s, b):
                        b.load_kg = round(limit, 1)
                if b.target_pace_s_km is not None and not pace_ok:
                    b.target_pace_s_km = None


# --- The planner ----------------------------------------------------------------

@dataclass
class GeminiPlanner:
    """A generator.Personalizer that writes the whole plan with Gemini."""
    client: object  # GeminiClient, or a fake with generate_json
    context: dict | None = None
    config: RuleConfig = DEFAULT_CONFIG
    name: str = "gemini"
    # A rebuild writes from this week on; the ones before already happened.
    first_week: int = 1
    _last: list[Week] | None = field(default=None, repr=False)
    # Weeks of _last whose steps still have to be written.
    _pending: list[int] = field(default_factory=list, repr=False)
    log: list[dict] = field(default_factory=list, repr=False)
    # Seconds one plan may spend on Gemini; past it the rule plan is used,
    # so the app (which waits 150 s) always gets a plan. None: no limit.
    budget_s: float | None = None
    _deadline: float | None = field(default=None, repr=False)

    @property
    def model_version(self) -> str:
        model, lite = getattr(self.client, "model", "gemini"), getattr(self.client, "lite_model", None)
        return f"{model}{f'/{lite}' if lite else ''}+{PROMPT_VERSION}"

    def with_context(self, context: dict | None, first_week: int = 1,
                     max_budget_s: float | None = None) -> "GeminiPlanner":
        """A planner for one job, with its own time budget and token count."""
        budget = min((b for b in (self.budget_s, max_budget_s) if b), default=None)
        deadline = time.monotonic() + budget if budget else None
        client = self.client.for_job() if hasattr(self.client, "for_job") else self.client
        return replace(self, client=client, context=context, first_week=first_week, budget_s=budget, _last=None, _pending=[],
                       log=[], _deadline=deadline)

    def _call(self, *args, **kw) -> dict:
        if self._deadline is not None:
            if time.monotonic() > self._deadline - 3:
                raise TimeoutError(f"AI time budget of {self.budget_s:.0f} s used up")
            kw["deadline"] = self._deadline
        return self.client.generate_json(*args, **kw)

    # Personalizer protocol: the generator passes the rule plan as the frame.
    def personalize(self, req: PlanRequest, targets: SegmentTargets | None,
                    weeks: list[Week], errors: list[Violation]) -> list[Week]:
        open_weeks = [w.number for w in weeks if w.number >= self.first_week]
        if self._pending:
            pass  # a call failed last time: write only the weeks still missing
        elif self._last is None or any(e.code in OUTLINE_CODES for e in errors):
            self._last = self._outline(req, targets, weeks, errors if self._last is not None else [])
            self._pending = open_weeks
        else:
            self._pending = sorted({e.week for e in errors if e.week is not None}) or open_weeks
        self._details(req, targets, self._last, errors)
        fit_limits(req, [w for w in self._last if w.number >= self.first_week])
        return self._last

    def _outline(self, req, targets, frame, errors) -> list[Week]:
        from .generator import repair
        brief = athlete_brief(req, targets, self.context)
        rules = hard_rules(req, frame, self.config)
        todo = [w for w in frame if w.number >= self.first_week]
        done = [w for w in frame if w.number < self.first_week]
        prompt = (
            "Write the outline of this athlete's plan: every week's focus and its sessions "
            "(date, type, title, minutes, RPE, key or not). Steps come later.\n\n"
            f"Athlete:\n{json.dumps(brief, indent=1)}\n\n"
            f"Calendar (fixed):\n{json.dumps(_frame(todo, req, self.config), indent=1)}\n\n"
            f"Hard rules:\n{rules}\n"
        )
        if done:
            recent = [{"week": w.number, "lighter": w.is_deload, "load": w.planned_load,
                       "run_minutes": run_minutes(w)} for w in done[-4:]]
            prompt += (f"\nWeeks 1 to {done[-1].number} already happened. Write weeks {todo[0].number} to "
                       f"{todo[-1].number} only, building on the last ones as planned:\n{json.dumps(recent)}\n")
        if errors:
            prompt += f"\nThe last version broke these rules; fix them:\n{_errors_text(errors)}\n"
        last_problem = ""
        for attempt in range(2):
            data = self._call(SYSTEM, prompt + last_problem, outline_schema(),
                              max_output_tokens=16384, thinking_budget=2048, step="outline")
            try:
                weeks = outline_to_weeks(data, frame, self.first_week)
            except (KeyError, TypeError, ValueError) as exc:
                self.log.append({"step": "outline", "error": str(exc)[:200]})
                if attempt == 1:
                    raise
                last_problem = f"\nYour previous outline could not be used: {exc}. Write every week asked for.\n"
                continue
            repair(req, weeks, self.config)
            problems = [e for e in validate(req, weeks, self.config)
                        if e.code in OUTLINE_CODES and (e.week or 0) >= self.first_week]
            self.log.append({"step": "outline", "violations": len(problems)})
            if not problems:
                return weeks
            if self._deadline is not None and time.monotonic() > self._deadline - 0.6 * self.budget_s:
                return weeks  # no time for a second outline; the details still need theirs
            last_problem = f"\nYour previous outline broke these rules; fix them:\n{_errors_text(problems)}\n"
        return weeks  # the generator's validation decides

    def _details(self, req, targets, weeks: list[Week], errors: list[Violation]) -> None:
        """Writes the pending weeks' steps. Weeks that arrive are kept even
        if another call fails, so the next attempt asks only for the rest."""
        allowed = Allowed(req.constraints)
        ids = sorted(e for e in CATALOG if allowed.ok(e))
        catalog = {e: CATALOG[e].name for e in ids}
        brief = athlete_brief(req, targets, self.context)
        rules = hard_rules(req, weeks, self.config)
        outline_text = [{"week": w.number, "phase": w.phase, "lighter": w.is_deload,
                         "sessions": [{"date": s.scheduled_on.isoformat(), "type": s.type, "title": s.title,
                                       "minutes": s.target_minutes, "rpe": s.target_rpe} for s in w.sessions]}
                        for w in weeks if w.number >= self.first_week]
        chunks: list[list[int]] = []
        for n in self._pending:  # up to CHUNK_WEEKS weeks in a row per call
            if chunks and n == chunks[-1][-1] + 1 and len(chunks[-1]) < CHUNK_WEEKS:
                chunks[-1].append(n)
            else:
                chunks.append([n])

        def one(chunk: list[int]) -> dict:
            mine = [o for o in outline_text if o["week"] in chunk]
            near = [o for o in outline_text if min(chunk) - 1 <= o["week"] <= max(chunk) + 1]
            prompt = (
                f"Write the sessions for weeks {chunk[0]} to {chunk[-1]} in full: title, description "
                "and steps. Keep each session's date, type, minutes and RPE from the outline.\n"
                "Steps: every session starts with a warm-up step (5 to 10 minutes, easy effort; at least 3 "
                "minutes when the session is under 30) and ends with a cool-down step (about 5 minutes of "
                "easy movement or stretching). A warm-up or cool-down of drills or stretches uses exercise_id "
                "mobility, and its notes name the body areas for that day's work (for example 'Hips, ankles and "
                "shoulders'); the app turns them into moves with amounts. The main work comes between them; strength sessions have 3 to "
                "5 exercises there. The warm-up and cool-down count towards the session's minutes. "
                "Repeats are one step with "
                "sets = rounds, the work as duration_s or distance_m, and the rest in notes (for example "
                "'Walk 90 seconds after each jog'). Strength steps give sets and reps, and every step with a "
                "weight has load_kg or a load hint in notes ('Use a weight you could lift 3 more times'). Reps and "
                "times of one-sided exercises (split squats, step ups, dead bug, Pallof press, suitcase hold, "
                "Copenhagen plank) are for each side. Walking and rest steps have exercise_id null.\n\n"
                f"Athlete:\n{json.dumps(brief, indent=1)}\n\n"
                f"{_station_lines(req)}\n\n"
                f"Exercise list (exercise_id: name):\n{json.dumps(catalog)}\n\n"
                f"Outline around these weeks, for continuity:\n{json.dumps(near, indent=1)}\n\n"
                f"Sessions to write now:\n{json.dumps(mine, indent=1)}\n\n"
                f"Hard rules:\n{rules}\n"
            )
            mine_errors = [e for e in errors if e.week in chunk]
            if mine_errors:
                prompt += f"\nThe last version of these weeks broke these rules; fix them:\n{_errors_text(mine_errors)}\n"
            return self._call(SYSTEM, prompt, detail_schema(ids), max_output_tokens=32768, lite=True, step="details")

        failed: Exception | None = None
        with ThreadPoolExecutor(max_workers=min(8, len(chunks) or 1)) as pool:
            calls = [(chunk, pool.submit(one, chunk)) for chunk in chunks]
        for chunk, call in calls:
            try:
                apply_details([w for w in weeks if w.number in chunk], call.result())
            except Exception as exc:
                failed = exc
                continue
            self._pending = [n for n in self._pending if n not in chunk]
            self.log.append({"step": "details", "weeks": chunk})
        if failed is not None:
            raise failed
