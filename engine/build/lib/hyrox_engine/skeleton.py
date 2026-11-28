"""Rules layer of plan generation: weeks to race, phases, weekly shape,
deloads, taper and load budget (plan rules doc, "Training principles";
architecture doc, "Plan generation", step 2)."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, timedelta

from .config import DEFAULT_CONFIG, RuleConfig
from .model import Phase
from .prediction import Benchmarks
from .targets import PastSplits


@dataclass(frozen=True)
class Constraints:
    """From injuries and health conditions. Applied before anything else."""
    avoid_body_areas: frozenset[str] = frozenset()
    avoid_exercises: frozenset[str] = frozenset()
    # Highest target RPE allowed (a condition's intensity cap).
    intensity_cap: int | None = None


@dataclass(frozen=True)
class Athlete:
    """About the athlete (intake, health data consent). All optional."""
    experience: str | None = None  # first_race | some_races | many_races
    age: int | None = None
    height_cm: int | None = None
    weight_kg: int | None = None
    sex: str | None = None  # men | women


# How much running the athlete can do now, slowest first.
RUNNING_LEVELS = ("beginner", "novice", "runner")
# Longest single run (seconds) allowed in the first two weeks, by level.
FIRST_WEEKS_MAX_RUN_S = {"beginner": 180, "novice": 40 * 60, "runner": None}
# Joints that make running higher risk when an athlete flags them.
RUN_IMPACT_AREAS = frozenset({"knees", "ankles", "hips"})


@dataclass(frozen=True)
class PlanRequest:
    start_date: date
    tier: str  # finisher | racer
    goal_type: str = "finish"  # finish | target | beat
    goal_seconds: int | None = None
    race_date: date | None = None
    format: str = "singles"  # singles | doubles | relay
    division: str = "open"
    weight_class: str = "men"
    days_per_week: int | None = None
    max_session_minutes: int = 90
    past_splits: PastSplits | None = None
    benchmarks: Benchmarks = field(default_factory=Benchmarks)
    constraints: Constraints = field(default_factory=Constraints)
    athlete: Athlete = field(default_factory=Athlete)
    # Doubles: this partner's share of station work. Relay: rounds run.
    work_split: float = 0.5
    relay_rounds: tuple[int, ...] = (1, 2)

    def __post_init__(self) -> None:
        if self.tier not in ("finisher", "racer"):
            raise ValueError("tier must be finisher or racer")
        if self.format not in ("singles", "doubles", "relay"):
            raise ValueError("format must be singles, doubles or relay")
        if self.days_per_week is not None and not 3 <= self.days_per_week <= 6:
            raise ValueError("days per week must be 3 to 6")
        if not 30 <= self.max_session_minutes <= 180:
            raise ValueError("max session length must be 30 to 180 minutes")
        if self.race_date is not None and self.race_date <= self.start_date:
            raise ValueError("race date must be after the start date")
        if self.goal_type != "finish" and self.goal_seconds is None:
            raise ValueError("a time goal needs goal_seconds")


def running_level(req: PlanRequest) -> str:
    """beginner: can't yet run 20 minutes non-stop (no 5K time and no race
    behind them, or a 5K slower than 35 min). novice: runs, but not much
    (5K over 30 min, or no time but some races). runner: everyone else.
    Sore knees, ankles or hips drop a runner to novice. [Guess] thresholds."""
    five_k = req.benchmarks.five_km_s
    one_k = req.benchmarks.one_km_s
    if five_k is None and one_k is not None:
        five_k = one_k * 5 + 60
    raced = req.athlete.experience in ("some_races", "many_races") or req.past_splits is not None
    if five_k is None and req.past_splits is not None:
        # Race km splits include fatigue from the stations; a 6:30/km race
        # average is roughly a 30 minute fresh 5K [Guess].
        avg_km = sum(req.past_splits.runs) / len(req.past_splits.runs)
        five_k = round((avg_km - 30) * 5)
    if five_k is None:
        level = "novice" if raced else "beginner"
    elif five_k >= 35 * 60:
        level = "beginner" if not raced else "novice"
    elif five_k >= 30 * 60:
        level = "novice"
    else:
        level = "runner"
    if level == "runner" and req.constraints.avoid_body_areas & RUN_IMPACT_AREAS:
        level = "novice"
    return level


def has_pace_basis(req: PlanRequest) -> bool:
    """Paces need something real behind them: a time goal, a benchmark or
    past splits. Without one, runs are set by effort only."""
    b = req.benchmarks
    return (req.goal_seconds is not None or b.five_km_s is not None or b.one_km_s is not None
            or req.past_splits is not None)


@dataclass(frozen=True)
class Skeleton:
    start_date: date  # a Monday
    weeks: int
    phases: tuple[Phase, ...]
    deload_weeks: frozenset[int]
    taper_weeks: tuple[int, ...]
    # Volume multiplier per week number, relative to the template.
    multipliers: dict[int, float]

    def phase_of(self, week: int) -> Phase:
        for p in self.phases:
            if p.first_week <= week <= p.last_week:
                return p
        raise KeyError(week)


FOCUS = {
    "base": "Aerobic base and strength foundations",
    "build": "Race-specific work: compromised running and stations",
    "peak": "Race pace, full simulations, sharpening",
    "taper": "Freshen up for race day",
}


def monday_on_or_before(d: date) -> date:
    return d - timedelta(days=d.weekday())


def plan_weeks(req: PlanRequest, config: RuleConfig = DEFAULT_CONFIG) -> tuple[date, int]:
    """(first Monday, number of weeks). The race falls in the last week."""
    if req.race_date is None:
        start = monday_on_or_before(req.start_date)
        if start < req.start_date:
            start += timedelta(days=7)
        return start, config.default_weeks_without_race
    race_monday = monday_on_or_before(req.race_date)
    start = monday_on_or_before(req.start_date)
    if start < req.start_date:
        start += timedelta(days=7)
    weeks = (race_monday - start).days // 7 + 1
    if weeks > config.max_weeks:
        # Too far out: the plan covers the last max_weeks before the race.
        start = race_monday - timedelta(weeks=config.max_weeks - 1)
        weeks = config.max_weeks
    if weeks < 1:
        raise ValueError("race is too close to build a plan")
    return start, weeks


def split_phases(weeks: int, has_race: bool) -> tuple[Phase, ...]:
    """Base, build, peak, then a 1 to 2 week taper [Guess on lengths]."""
    taper = 0
    if has_race:
        taper = 2 if weeks >= 10 else 1 if weeks >= 3 else 0
    rest = weeks - taper
    if rest < 4:
        parts = [("build", rest)]
    else:
        base = round(rest * 0.4)
        build = round(rest * 0.4)
        peak = rest - base - build
        parts = [("base", base), ("build", build), ("peak", peak)]
    if taper:
        parts.append(("taper", taper))
    phases = []
    week = 1
    for kind, n in parts:
        if n <= 0:
            continue
        phases.append(Phase(kind, week, week + n - 1, FOCUS[kind]))
        week += n
    return tuple(phases)


def build_skeleton(req: PlanRequest, config: RuleConfig = DEFAULT_CONFIG) -> Skeleton:
    start, weeks = plan_weeks(req, config)
    phases = split_phases(weeks, req.race_date is not None)
    taper = tuple(w for p in phases if p.type == "taper" for w in range(p.first_week, p.last_week + 1))
    # No deload in the taper, nor in the week just before it: the taper is the
    # reduction, and a deload there would make the first taper week heavier.
    no_deload = set(taper) | ({taper[0] - 1} if taper else set())
    deloads = frozenset(w for w in range(1, weeks + 1)
                        if w % config.deload_every == 0 and w not in no_deload)
    cap = config.tier(req.tier).max_weekly_load_increase
    ramp = min(config.base_weekly_ramp, cap)
    multipliers: dict[int, float] = {}
    level = 1.0
    for w in range(1, weeks + 1):
        if w in taper:
            idx = taper.index(w)
            factors = config.taper_factors[-len(taper):]
            multipliers[w] = round(level * factors[idx], 3)
        elif w in deloads:
            multipliers[w] = round(level * config.deload_factor, 3)
        else:
            phase = next(p.type for p in phases if p.first_week <= w <= p.last_week)
            if w > 1 and phase != "peak":
                level = min(level * (1 + ramp), config.max_volume_multiplier)
            multipliers[w] = round(level, 3)
    return Skeleton(start, weeks, phases, deloads, taper, multipliers)
