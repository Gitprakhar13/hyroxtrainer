"""What a coach adds on top of the weekly shape: which stations need the most
work, what each station depends on, and which lifts and accessories build
those qualities. Rules and defaults are [Guess] values for coach review
(plan rules doc, "A complete plan builder")."""

from __future__ import annotations

from dataclasses import dataclass

from .config import DEFAULT_CONFIG
from .race import STATIONS
from .targets import SegmentTargets

# What each station depends on, most important first.
STATION_NEEDS: dict[int, tuple[str, ...]] = {
    1: ("lats_core", "upper_endurance", "engine"),        # SkiErg
    2: ("leg_strength", "hip_drive", "engine"),           # Sled push
    3: ("back_grip", "hinge", "leg_strength"),            # Sled pull
    4: ("power", "engine", "single_leg"),                 # Burpee broad jumps
    5: ("hip_drive", "back_grip", "core"),                # Row
    6: ("grip", "core", "back_grip"),                     # Farmers carry
    7: ("single_leg", "glutes", "core"),                  # Sandbag lunges
    8: ("squat_endurance", "shoulders", "engine"),        # Wall balls
}

QUALITY_LABELS = {
    "lats_core": "lats and core", "upper_endurance": "upper-body endurance", "engine": "engine",
    "leg_strength": "leg strength", "hip_drive": "hip drive", "back_grip": "back and grip",
    "hinge": "hip hinge", "power": "power", "single_leg": "single-leg strength", "grip": "grip",
    "core": "core", "glutes": "glutes", "squat_endurance": "squat endurance", "shoulders": "shoulders",
}


@dataclass(frozen=True)
class Rx:
    """One accessory or lift with its default prescription."""
    exercise_id: str
    label: str
    sets: int = 3
    reps: int | None = None
    duration_s: int | None = None
    distance_m: int | None = None
    notes: str | None = None


# Accessories that build each quality. A few options each, rotated by block.
ACCESSORIES: dict[str, tuple[Rx, ...]] = {
    "lats_core": (Rx("lat_pulldown", "Lat pulldown", reps=10), Rx("hanging_knee_raise", "Hanging knee raises", reps=10)),
    "upper_endurance": (Rx("db_press", "Dumbbell press", reps=12), Rx("lat_pulldown", "Lat pulldown", reps=15)),
    "engine": (Rx("kb_swing", "Kettlebell swings", reps=20), Rx("burpee", "Burpees", reps=10)),
    "leg_strength": (Rx("leg_press", "Leg press", reps=10), Rx("bulgarian_split_squat", "Bulgarian split squat", reps=8)),
    "hip_drive": (Rx("hip_thrust", "Hip thrust", reps=10), Rx("kb_swing", "Kettlebell swings", reps=15)),
    "back_grip": (Rx("bent_over_row", "Bent-over row", reps=10), Rx("cable_row", "Cable row", reps=12)),
    "hinge": (Rx("romanian_deadlift", "Romanian deadlift", reps=8), Rx("kb_swing", "Kettlebell swings", reps=15)),
    "power": (Rx("box_jump", "Box jumps", reps=6), Rx("kb_swing", "Kettlebell swings", reps=12)),
    "single_leg": (Rx("walking_lunge", "Walking lunges", distance_m=30), Rx("bulgarian_split_squat", "Bulgarian split squat", reps=8)),
    "grip": (Rx("farmer_hold", "Farmer hold", duration_s=45), Rx("plate_pinch", "Plate pinch", duration_s=30)),
    "core": (Rx("pallof_press", "Pallof press", reps=10), Rx("dead_bug", "Dead bugs", reps=10)),
    "glutes": (Rx("hip_thrust", "Hip thrust", reps=10), Rx("walking_lunge", "Walking lunges", distance_m=30)),
    "squat_endurance": (Rx("wall_sit", "Wall sit", duration_s=45), Rx("goblet_squat", "Goblet squats", reps=15)),
    "shoulders": (Rx("db_press", "Dumbbell press", reps=10), Rx("db_thruster", "Dumbbell thrusters", reps=10)),
}

# How to choose a weight when the plan can't name one.
HEAVY = "Use a heavy weight you could lift 2 more times"
MODERATE = "Use a weight you could lift 3 more times"
WEIGHTED = frozenset({
    "back_squat", "romanian_deadlift", "goblet_squat", "bulgarian_split_squat", "leg_press", "hip_thrust",
    "cable_row", "push_press", "db_press", "db_thruster", "deadlift", "bent_over_row", "lat_pulldown",
    "kb_swing", "pallof_press"})
HELD = frozenset({"farmer_hold", "suitcase_hold", "plate_pinch"})
HOLD = "Use a weight you can only just hold until the end"

# Main lifts by slot; each rotates every 3-week block so they don't go stale.
MAIN_LOWER_SQUAT = (Rx("back_squat", "Back squat", sets=4, reps=5, notes=HEAVY),
                    Rx("bulgarian_split_squat", "Bulgarian split squat", sets=4, reps=6))
MAIN_LOWER_HINGE = (Rx("deadlift", "Deadlift", sets=4, reps=4, notes=HEAVY),
                    Rx("romanian_deadlift", "Romanian deadlift", sets=4, reps=6))
UPPER_PULL = (Rx("pull_up", "Pull ups", reps=8), Rx("bent_over_row", "Bent-over row", reps=8))
PRESS = (Rx("push_press", "Push press", reps=5), Rx("db_press", "Dumbbell press", reps=8))
CORE_FINISHER = (Rx("dead_bug", "Dead bugs", sets=2, reps=10), Rx("pallof_press", "Pallof press", sets=2, reps=10),
                 Rx("copenhagen_plank", "Copenhagen plank", sets=2, duration_s=20),
                 Rx("hanging_knee_raise", "Hanging knee raises", sets=2, reps=10))
GRIP_FINISHER = (Rx("farmer_hold", "Farmer hold", sets=2, duration_s=45), Rx("plate_pinch", "Plate pinch", sets=2, duration_s=30))

# Where first-timers usually lose the most time, used without splits [Guess].
DEFAULT_WEAKNESS = (2, 8, 4, 7, 3, 5, 1, 6)


@dataclass(frozen=True)
class Weakness:
    """Stations weakest first, with seconds behind target where known."""
    order: tuple[int, ...]
    gaps: dict[int, int]

    @property
    def known(self) -> bool:
        return bool(self.gaps)

    def top(self, n: int) -> list[int]:
        return list(self.order[:n])

    def reason(self, station: int) -> str:
        name = STATIONS[station - 1].name
        gap = self.gaps.get(station)
        if gap and gap > 0:
            return f"{name.lower()}, {gap} s slower than typical"
        return name.lower() if self.known else f"{name.lower()}, where most first-timers lose time"


def rank_stations(targets: SegmentTargets | None, past_station_s: tuple[int, ...] | None,
                  bench_station_s: dict[int, int] | None,
                  typical_shares: tuple[float, ...] = DEFAULT_CONFIG.station_shares) -> Weakness:
    """Rank stations by how much more of your station time each one takes
    than it does for a typical athlete. Benchmarks (newer) win over past
    race splits. `gaps` is seconds over the typical split at your level, or
    over target when only benchmarks are known."""
    actual: dict[int, int] = {}
    if past_station_s:
        actual.update({i + 1: s for i, s in enumerate(past_station_s)})
    if bench_station_s:
        actual.update({st: s for st, s in bench_station_s.items() if 1 <= st <= 8})
    if not actual:
        return Weakness(DEFAULT_WEAKNESS, {})
    if len(actual) == 8:
        total = sum(actual.values())
        expected = {st: typical_shares[st - 1] * total for st in actual}
    elif targets is not None:
        expected = {st: targets.station_seconds[st - 1] for st in actual}
    else:
        return Weakness(DEFAULT_WEAKNESS, {})
    ratio = {st: actual[st] / max(1.0, expected[st]) for st in actual}
    known = sorted(actual, key=lambda st: -ratio[st])
    rest = [st for st in DEFAULT_WEAKNESS if st not in actual]
    return Weakness(tuple(known + rest), {st: round(actual[st] - expected[st]) for st in actual})


def focus_stations(weakness: Weakness, week: int, count: int = 2) -> list[int]:
    """The weakest `count` stations, plus one rotating maintenance station
    every other week so nothing gets forgotten."""
    focus = weakness.top(count)
    others = [st for st in weakness.order if st not in focus]
    if others and week % 2 == 0:
        focus.append(others[(week // 2) % len(others)])
    return focus


def accessories_for(weakness: Weakness, block: int, used: set[str], n: int = 2) -> list[tuple[Rx, int, str]]:
    """Two accessories for the weakest stations' top needs, avoiding repeats
    within the session. Returns (prescription, station it serves, quality)."""
    picks: list[tuple[Rx, int, str]] = []
    for st in weakness.order:
        for quality in STATION_NEEDS[st]:
            if quality == "engine":
                continue  # running and station days cover the engine
            options = ACCESSORIES[quality]
            rx = options[block % len(options)]
            if rx.exercise_id in used:
                rx = options[(block + 1) % len(options)]
            if rx.exercise_id in used:
                continue
            picks.append((rx, st, quality))
            used.add(rx.exercise_id)
            break
        if len(picks) == n:
            break
    return picks
