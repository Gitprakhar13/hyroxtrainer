"""Session templates: the science-backed defaults the generator starts from.
The AI step may later rewrite blocks inside these limits; the validator has
the last word either way. Minutes, RPE and paces are [Guess] values."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import timedelta

from .coaching import (CORE_FINISHER, GRIP_FINISHER, MAIN_LOWER_HINGE, MAIN_LOWER_SQUAT, PRESS,
                       QUALITY_LABELS, UPPER_PULL, Rx, Weakness, accessories_for,
                       focus_stations, rank_stations)
from .config import DEFAULT_CONFIG, RuleConfig
from .exercises import CATALOG, STATION_EXERCISES
from .model import Block, Session, Week
from .race import STATIONS, station_weights
from .skeleton import Constraints, PlanRequest, Skeleton
from .targets import SegmentTargets

# Weekday for each training day, by days per week (0 = Monday). Sunday rest.
DAY_SLOTS = {
    3: (1, 3, 5),
    4: (0, 1, 3, 5),
    5: (0, 1, 2, 4, 5),
    6: (0, 1, 2, 3, 4, 5),
}

# Weekly shape: about 3 endurance sessions and 2 strength sessions, plus one
# Hyrox-format session once the base is in (plan rules doc). Listed in the
# same order as DAY_SLOTS, so strength and hard running fall on different days.
WEEK_SHAPES = {
    "base": {
        3: ("intervals", "strength", "long_run"),
        4: ("easy_run", "strength", "intervals", "long_run"),
        5: ("easy_run", "strength", "intervals", "strength", "long_run"),
        6: ("easy_run", "strength", "intervals", "recovery", "strength", "long_run"),
    },
    "race_specific": {
        3: ("intervals", "compromised_run", "long_run"),
        4: ("intervals", "strength", "compromised_run", "long_run"),
        5: ("strength", "intervals", "strength", "compromised_run", "long_run"),
        6: ("easy_run", "strength", "intervals", "strength", "compromised_run", "long_run"),
    },
}

# (minutes, RPE, key session?) at volume multiplier 1.0.
BASE_DOSE = {
    "easy_run": (45, 4, False),
    "long_run": (75, 4, True),
    "intervals": (50, 8, True),
    "tempo": (45, 7, False),
    "compromised_run": (55, 7, True),
    "hyrox_sim": (70, 8, True),
    "station_skill": (45, 6, False),
    "strength": (55, 7, False),
    "recovery": (30, 2, False),
}

RATIONALE = {
    "easy_run": "Easy aerobic running builds the base that carries you through 8 km.",
    "long_run": "The long easy run grows endurance; most of race time is running.",
    "intervals": "1 km repeats at fresh pace raise the speed your race pace comes from.",
    "tempo": "Steady threshold running teaches you to hold pace when it starts to hurt.",
    "compromised_run": "Running straight off station work, like race day: race pace on tired legs.",
    "hyrox_sim": "A race rehearsal for pacing, transitions and how the stations feel in order.",
    "station_skill": "Technique and capacity on the stations where you lose the most time.",
    "strength": "Heavy, low-rep strength for sleds, lunges and wall balls.",
    "recovery": "Easy movement and mobility so the hard days stay hard.",
}

TITLES = {
    "easy_run": "Easy run", "long_run": "Long run", "intervals": "1 km intervals",
    "tempo": "Tempo run", "compromised_run": "Compromised running", "hyrox_sim": "Hyrox simulation",
    "station_skill": "Station skills", "strength": "Strength", "recovery": "Recovery",
}


@dataclass(frozen=True)
class Paces:
    race_s_km: int     # average race km pace
    fresh_s_km: int    # interval pace (race pace minus the compromised-run penalty)
    easy_s_km: int

    @staticmethod
    def from_targets(targets: SegmentTargets | None, tier: str,
                     config: RuleConfig = DEFAULT_CONFIG) -> "Paces":
        if targets is not None:
            race = round(targets.average_run_pace_s_km)
        else:
            # No time goal: a typical first-timer pace [Guess].
            race = 390 if tier == "finisher" else 340
        fresh = race - config.compromised_run_penalty_s
        easy = race + config.easy_pace_offset_s
        return Paces(race, max(fresh, 150), min(easy, 900))


def clamp(v: int, lo: int, hi: int) -> int:
    return max(lo, min(hi, v))


class Allowed:
    """Swaps exercises an injury or condition rules out."""

    def __init__(self, constraints: Constraints):
        self.c = constraints

    def ok(self, exercise_id: str) -> bool:
        if exercise_id in self.c.avoid_exercises:
            return False
        e = CATALOG.get(exercise_id)
        return e is None or not (e.body_areas & self.c.avoid_body_areas)

    def pick(self, exercise_id: str) -> str | None:
        if self.ok(exercise_id):
            return exercise_id
        e = CATALOG.get(exercise_id)
        for sub in (e.substitutes if e else ()):
            if self.ok(sub):
                return sub
        for fallback in ("bike", "row", "mobility"):
            if self.ok(fallback):
                return fallback
        return None

    def rpe(self, rpe: int | None) -> int | None:
        if rpe is None or self.c.intensity_cap is None:
            return rpe
        return min(rpe, self.c.intensity_cap)


def _block(allowed: Allowed, exercise_id: str, label: str, **kw) -> Block | None:
    chosen = allowed.pick(exercise_id)
    if chosen is None:
        return None
    if chosen != exercise_id:
        sub = CATALOG[chosen]
        label = f"{sub.name} (instead of {CATALOG[exercise_id].name.lower()})"
        pace = kw.pop("target_pace_s_km", None)
        distance = kw.pop("distance_m", None)
        kw.pop("load_kg", None)  # race loads don't carry over to a swap
        if chosen in ("bike", "row", "skierg", "mobility"):
            if distance and "duration_s" not in kw:
                kw["duration_s"] = round(distance / 1000 * (pace or 360))
        elif kw.get("reps") is None and kw.get("duration_s") is None:
            kw["reps"] = 10
    if "target_rpe" in kw:
        kw["target_rpe"] = allowed.rpe(kw["target_rpe"])
    return Block(label=label, exercise_id=chosen, **kw)


def _station_block(allowed: Allowed, station: int, req: PlanRequest, fraction: float,
                   rpe: int) -> Block | None:
    st = STATIONS[station - 1]
    weights = station_weights(req.division, req.weight_class)
    work_scale = req.work_split * 2 if req.format == "doubles" else 1.0
    f = fraction * work_scale
    kw: dict = {"target_rpe": rpe}
    if st.exercise_id == "wall_balls":
        ball, height = weights["wall_balls"]
        kw.update(reps=max(10, round(100 * f)), load_kg=ball, notes=f"{ball} kg ball to {height} m")
    elif st.exercise_id in ("sled_push", "sled_pull"):
        kw.update(distance_m=max(12, round(50 * f)), load_kg=weights[st.exercise_id],
                  notes="Race weight including the sled")
    elif st.exercise_id == "farmers_carry":
        kw.update(distance_m=max(50, round(200 * f)), load_kg=weights["farmers_carry"], notes="Per hand")
    elif st.exercise_id == "sandbag_lunges":
        kw.update(distance_m=max(20, round(100 * f)), load_kg=weights["sandbag_lunges"])
    elif st.exercise_id == "burpee_broad_jump":
        kw.update(distance_m=max(20, round(80 * f)))
    else:  # SkiErg, row
        kw.update(distance_m=max(250, round(1000 * f)))
    return _block(allowed, st.exercise_id, st.name, **kw)


def _rx_block(allowed: Allowed, rx: Rx, rpe: int | None, sets: int | None = None) -> Block | None:
    return _block(allowed, rx.exercise_id, rx.label, sets=sets or rx.sets, reps=rx.reps,
                  duration_s=rx.duration_s, distance_m=rx.distance_m, target_rpe=rpe, notes=rx.notes)


def _finisher(allowed: Allowed, week_no: int, index: int) -> list[Block | None]:
    """A short core and grip finisher, rotating each week."""
    core = CORE_FINISHER[(week_no + index) % len(CORE_FINISHER)]
    grip = GRIP_FINISHER[(week_no + index) % len(GRIP_FINISHER)]
    return [_rx_block(allowed, core, 5), _rx_block(allowed, grip, 6)]


def _station_names(stations: list[int]) -> str:
    names = [STATIONS[s - 1].name.lower() for s in stations]
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]


def build_session(kind: str, day, week_no: int, mult: float, req: PlanRequest,
                  paces: Paces, targets: SegmentTargets | None, allowed: Allowed,
                  weakness: Weakness | None = None, index: int = 0) -> Session:
    """`index` counts sessions of this kind in the week (0 for the first
    strength day, 1 for the second)."""
    weakness = weakness or rank_stations(targets, None, None)
    rationale = RATIONALE[kind]
    minutes, rpe, key = BASE_DOSE[kind]
    if req.tier == "finisher":
        minutes = round(minutes * 0.85)
    minutes = clamp(round(minutes * mult / 5) * 5, 20, req.max_session_minutes)
    rpe = allowed.rpe(rpe)
    blocks: list[Block | None] = []

    def run_block(label: str, meters: int, pace: int, brpe: int, **kw):
        return _block(allowed, "run", label, distance_m=meters, target_pace_s_km=pace, target_rpe=brpe, **kw)

    if kind in ("easy_run", "long_run"):
        km = minutes * 60 / paces.easy_s_km
        blocks.append(run_block("Easy running", round(km * 1000 / 100) * 100, paces.easy_s_km, rpe,
                                notes="Conversational pace"))
    elif kind == "intervals":
        reps = clamp(round(4 * mult), 3, 8)
        blocks += [
            run_block("Warm-up", 2000, paces.easy_s_km, 3),
            run_block("1 km repeats", 1000, paces.fresh_s_km, rpe, sets=reps, notes="2 min easy jog between"),
            run_block("Cool-down", 1000, paces.easy_s_km, 2),
        ]
    elif kind == "tempo":
        blocks.append(run_block("Tempo", round(minutes * 0.6 * 60 / paces.race_s_km) * 1000, paces.race_s_km, rpe))
    elif kind == "compromised_run":
        rounds = clamp(round(4 * mult), 3, 6)
        stations = focus_stations(weakness, week_no, 2)[:2]
        rationale = f"{rationale} Stations: your weakest, {_station_names(stations)}."
        blocks.append(run_block("Warm-up", 1500, paces.easy_s_km, 3))
        for st in stations:
            blocks.append(_station_block(allowed, st, req, 0.5, rpe))
        blocks.append(run_block("1 km at race pace after each station", 1000, paces.race_s_km, rpe,
                                sets=rounds, notes=f"{rounds} rounds, alternating the stations above"))
    elif kind == "hyrox_sim":
        half = req.tier == "finisher" or week_no % 2 == 1
        stations = list(range(1, 5)) if half and week_no % 4 < 2 else list(range(5, 9)) if half else list(range(1, 9))
        if req.format == "relay":
            stations = list(req.relay_rounds)
        for st in stations:
            blocks.append(run_block(f"Run {st}", 1000, paces.race_s_km, rpe))
            blocks.append(_station_block(allowed, st, req, 1.0, rpe))
        minutes = clamp(max(minutes, len(stations) * 9), 20, req.max_session_minutes)
    elif kind == "station_skill":
        stations = focus_stations(weakness, week_no, 2)
        for st in stations:
            b = _station_block(allowed, st, req, 0.5, rpe)
            if b:
                b.sets = 4 if st in weakness.top(2) else 2
            blocks.append(b)
        blocks += _finisher(allowed, week_no, index)
        rationale = f"Technique and capacity where you lose the most time: {weakness.reason(stations[0])}."
    elif kind == "strength":
        sets = 4 if mult >= 1 else 3
        block_no = (week_no - 1) // 3          # lifts rotate every 3 weeks
        lower = (MAIN_LOWER_SQUAT if index % 2 == 0 else MAIN_LOWER_HINGE)[block_no % 2]
        pull = UPPER_PULL[(block_no + index) % 2]
        press = PRESS[(block_no + index) % 2]
        used = {lower.exercise_id, pull.exercise_id, press.exercise_id}
        extras = accessories_for(weakness, block_no + index, used, n=2)
        blocks += [
            _rx_block(allowed, lower, rpe, sets),
            _rx_block(allowed, pull, rpe),
            _rx_block(allowed, press, rpe),
        ]
        for rx, st, quality in extras:
            b = _rx_block(allowed, rx, max(5, rpe - 1))
            if b:
                b.notes = f"For your {STATIONS[st - 1].name.lower()} ({QUALITY_LABELS[quality]})"
            blocks.append(b)
        blocks += _finisher(allowed, week_no, index)
        targets_named = list(dict.fromkeys(st for _, st, _ in extras))
        if targets_named:
            first = targets_named[0]
            gap = weakness.gaps.get(first, 0)
            why = (f" ({STATIONS[first - 1].name.lower()} is {gap} s slower than typical for your time)" if gap > 0
                   else "" if weakness.known else ", where most first-timers lose time")
            rationale = (f"Heavy strength for sleds, lunges and wall balls, plus extra work for your "
                         f"{_station_names(targets_named)}{why}. Core and grip finish every session.")
    elif kind == "recovery":
        blocks += [
            _block(allowed, "bike", "Easy bike", duration_s=(minutes - 10) * 60, target_rpe=2),
            _block(allowed, "mobility", "Hips, ankles and upper back", duration_s=600),
        ]

    title = TITLES[kind]
    clean = [b for b in blocks if b is not None]
    if kind in ("easy_run", "long_run", "intervals", "tempo") and clean and all(b.exercise_id != "run" for b in clean):
        title = f"{title} (low impact)"
    return Session(day, kind, title, minutes, rpe, rationale, clean, key)


def build_weeks(req: PlanRequest, sk: Skeleton, targets: SegmentTargets | None,
                config: RuleConfig = DEFAULT_CONFIG) -> list[Week]:
    paces = Paces.from_targets(targets, req.tier, config)
    allowed = Allowed(req.constraints)
    weakness = rank_stations(targets, req.past_splits.stations if req.past_splits else None,
                             req.benchmarks.stations_s or None)
    days = req.days_per_week or config.tier(req.tier).default_days_per_week
    sim_every = config.tier(req.tier).sim_every_n_weeks
    weeks: list[Week] = []
    race_specific_count = 0
    for w in range(1, sk.weeks + 1):
        phase = sk.phase_of(w).type
        shape_key = "base" if phase == "base" else "race_specific"
        kinds = list(WEEK_SHAPES[shape_key][days])
        if phase in ("build", "peak") and w not in sk.deload_weeks:
            race_specific_count += 1
            if race_specific_count % sim_every == 0 and "compromised_run" in kinds:
                kinds[kinds.index("compromised_run")] = "hyrox_sim"
        week_start = sk.start_date + timedelta(weeks=w - 1)
        mult = sk.multipliers[w]
        sessions = []
        seen: dict[str, int] = {}
        for kind, wd in zip(kinds, DAY_SLOTS[days]):
            day = week_start + timedelta(days=wd)
            if req.race_date is not None and day >= req.race_date:
                continue  # nothing on or after race day
            if w in sk.taper_weeks and w == sk.weeks and kind in ("intervals", "compromised_run", "hyrox_sim", "strength"):
                # Race week: keep it short and sharp.
                kind = "easy_run" if kind != "strength" else "recovery"
            index = seen.get(kind, 0)
            seen[kind] = index + 1
            sessions.append(build_session(kind, day, w, mult, req, paces, targets, allowed, weakness, index))
        weeks.append(Week(w, week_start, phase, w in sk.deload_weeks, sessions))
    return weeks
