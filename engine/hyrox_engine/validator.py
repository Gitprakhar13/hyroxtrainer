"""Guardrail validator: every plan, template or AI, must pass before it is
saved (architecture doc, "Validate (rules)")."""

from __future__ import annotations

import re
from collections import defaultdict
from dataclasses import dataclass

from .config import DEFAULT_CONFIG, RuleConfig
from .exercises import CATALOG
from .model import HARD_RUN_TYPES, Block, Session, Week
from .progression import (EASY_START_MAX_RPE, EASY_START_WEEKS, HARD_RUNNING_FROM, HEAVY_LIFTS,
                          HEAVY_LIFTS_FROM, station_load_share)
from .race import station_weights
from .skeleton import FIRST_WEEKS_MAX_RUN_S, PlanRequest, has_pace_basis, running_level
from .templates import REPEATABLE, Allowed

# Weekly running time may rise this much over the last normal week, or by
# RUN_RISE_MIN_MINUTES, whichever is more [Guess].
RUN_RISE_SHARE = 0.15
RUN_RISE_MIN_MINUTES = 10
# Pace assumed for a run block given by distance with no pace (s/km).
ASSUMED_RUN_PACE = 420
LOADED_STATIONS = ("sled_push", "sled_pull", "farmers_carry", "sandbag_lunges")


@dataclass(frozen=True)
class Violation:
    code: str
    week: int | None
    message: str

    def to_dict(self) -> dict:
        return {"code": self.code, "week": self.week, "message": self.message}


def comparable_previous(weeks: list[Week], i: int, taper: set[int]) -> Week | None:
    """The last earlier week that was neither a deload nor taper week."""
    for j in range(i - 1, -1, -1):
        w = weeks[j]
        if not w.is_deload and w.number not in taper:
            return w
    return None


def piece_seconds(b: Block) -> int | None:
    """Length of one piece of a block (one rep of a repeat)."""
    if b.duration_s:
        return b.duration_s
    if b.distance_m and b.exercise_id == "run":
        return round(b.distance_m / 1000 * (b.target_pace_s_km or ASSUMED_RUN_PACE))
    return None


def run_minutes(week: Week) -> int:
    return sum(s.target_minutes for s in week.sessions if s.kind == "run")


_REST = re.compile(r"(\d+(?:\.\d+)?)\s*(s|sec|secs|seconds|min|mins|minutes)\b"
                   r"(?:[^.]*?\b(?:between|after each|after every)\b)", re.IGNORECASE)
_REST_LEAD = re.compile(r"\b(?:between|after each|after every)\b[^.]*?(\d+(?:\.\d+)?)\s*(s|sec|secs|seconds|min|mins|minutes)\b",
                        re.IGNORECASE)


def rest_seconds(notes: str | None) -> int:
    """Rest between pieces as written in a step's notes ("Walk 90 s after
    each jog", "2 min easy jog between")."""
    if not notes:
        return 0
    m = _REST.search(notes) or _REST_LEAD.search(notes)
    if not m:
        return 0
    value, unit = float(m.group(1)), m.group(2).lower()
    return round(value * (60 if unit.startswith("m") else 1))


def step_minutes(s: Session) -> float | None:
    """Minutes the steps add up to (rests written in notes included), or
    None if any step has no time."""
    total = 0.0
    for b in s.blocks:
        secs = piece_seconds(b)
        if secs is None:
            return None
        total += (secs + rest_seconds(b.notes)) * (b.sets or 1)
    return total / 60


def validate(req: PlanRequest, weeks: list[Week], config: RuleConfig = DEFAULT_CONFIG,
             strict: bool = False) -> list[Violation]:
    """`strict` adds checks only an AI plan is held to: steps that add up to
    the session's minutes and a description on every session."""
    out: list[Violation] = []
    level = running_level(req)
    pace_ok = has_pace_basis(req)
    race_weights = station_weights(req.division, req.weight_class)
    total_weeks = max((w.number for w in weeks), default=0)
    cap = config.tier(req.tier).max_weekly_load_increase
    allowed = Allowed(req.constraints)
    days_allowed = req.days_per_week or config.tier(req.tier).default_days_per_week
    taper = {w.number for w in weeks if w.phase == "taper"}

    for i, week in enumerate(weeks):
        # S3: weekly load rise capped by tier.
        if not week.is_deload and week.number not in taper:
            prev = comparable_previous(weeks, i, taper)
            if prev and prev.planned_load and week.planned_load > max(
                    prev.planned_load * (1 + cap), prev.planned_load + config.load_rise_floor) + 1:
                rise = week.planned_load / prev.planned_load - 1
                out.append(Violation("load_rise", week.number,
                                     f"Load rises {rise:.0%} over week {prev.number} (cap {cap:.0%})."))

        # Taper protection: each taper week lighter than the week before it.
        if week.number in taper and i > 0 and week.planned_load >= weeks[i - 1].planned_load:
            out.append(Violation("taper_not_lighter", week.number, "Taper week is not lighter than the week before."))

        # Deload weeks are lighter than the last normal week.
        if week.is_deload:
            prev = comparable_previous(weeks, i, taper)
            if prev and week.planned_load >= prev.planned_load:
                out.append(Violation("deload_not_lighter", week.number, "Deload week is not lighter."))

        # Running time grows gradually.
        if not week.is_deload and week.number not in taper:
            prev = comparable_previous(weeks, i, taper)
            if prev:
                before, now = run_minutes(prev), run_minutes(week)
                if now > before + max(before * RUN_RISE_SHARE, RUN_RISE_MIN_MINUTES):
                    out.append(Violation("run_time_rise", week.number,
                                         f"Running time rises from {before} to {now} min over week {prev.number}."))

        active = [s for s in week.sessions if s.type != "rest"]
        if len(active) > days_allowed:
            out.append(Violation("too_many_sessions", week.number,
                                 f"{len(active)} sessions, but only {days_allowed} days are available."))

        by_day = defaultdict(list)
        for s in active:
            by_day[s.scheduled_on].append(s)
            if s.target_minutes > req.max_session_minutes:
                out.append(Violation("session_too_long", week.number,
                                     f"{s.title} on {s.scheduled_on} is {s.target_minutes} min (max {req.max_session_minutes})."))
            if req.race_date and s.scheduled_on >= req.race_date:
                out.append(Violation("after_race", week.number, f"{s.title} is on or after race day."))
            cap_rpe = req.constraints.intensity_cap
            rpes = [s.target_rpe] + [b.target_rpe for b in s.blocks]
            if cap_rpe is not None and any(r is not None and r > cap_rpe for r in rpes):
                out.append(Violation("intensity_cap", week.number,
                                     f"{s.title} on {s.scheduled_on} goes above RPE {cap_rpe}."))
            out += _session_checks(req, week.number, s, level, pace_ok, race_weights, total_weeks, strict)
            for b in s.blocks:
                if b.exercise_id and b.exercise_id in CATALOG and not allowed.ok(b.exercise_id):
                    out.append(Violation("avoided_movement", week.number,
                                         f"{b.label} in {s.title} uses a movement to avoid."))

        # Separate strength and hard running: different days.
        for day, items in by_day.items():
            types = {s.type for s in items}
            if "strength" in types and types & HARD_RUN_TYPES:
                out.append(Violation("strength_with_hard_run", week.number,
                                     f"Strength and hard running are both on {day}."))
            if len(items) > 1:
                out.append(Violation("two_sessions_one_day", week.number, f"Two sessions on {day}."))
    return out


def _session_checks(req: PlanRequest, week: int, s: Session, level: str, pace_ok: bool,
                    race_weights: dict, total_weeks: int, strict: bool) -> list[Violation]:
    out: list[Violation] = []
    where = f"{s.title} on {s.scheduled_on}"

    # Start where the athlete is.
    max_run = FIRST_WEEKS_MAX_RUN_S[level]
    if week <= 2 and max_run is not None:
        for b in s.blocks:
            if b.exercise_id == "run" and (piece_seconds(b) or 0) > max_run + 60:
                out.append(Violation("run_too_long_to_start", week,
                                     f"{where}: one run of {round(piece_seconds(b) / 60)} min, but a {level} "
                                     f"starts with at most {max_run // 60} min at a time."))
    if week <= EASY_START_WEEKS[level]:
        rpes = [s.target_rpe] + [b.target_rpe for b in s.blocks]
        if any(r is not None and r > EASY_START_MAX_RPE for r in rpes):
            out.append(Violation("too_hard_too_soon", week,
                                 f"{where} goes above RPE {EASY_START_MAX_RPE} in the first weeks for a {level}."))
    if s.type in HARD_RUN_TYPES and week < HARD_RUNNING_FROM[level]:
        out.append(Violation("hard_running_too_soon", week,
                             f"{where}: hard running starts in week {HARD_RUNNING_FROM[level]} for a {level}."))
    if week < HEAVY_LIFTS_FROM[level] and any(b.exercise_id in HEAVY_LIFTS for b in s.blocks):
        out.append(Violation("heavy_lift_too_soon", week,
                             f"{where}: heavy barbell lifts start in week {HEAVY_LIFTS_FROM[level]} for a {level}."))
    share = station_load_share(level, week, total_weeks)
    for b in s.blocks:
        if b.exercise_id in LOADED_STATIONS and b.load_kg is not None:
            limit = race_weights[b.exercise_id] * share
            if b.load_kg > limit + 0.5:
                out.append(Violation("station_load_too_soon", week,
                                     f"{where}: {b.label} at {b.load_kg:g} kg; at most {limit:g} kg this early."))
        if b.load_kg is not None and b.exercise_id in LOADED_STATIONS and b.load_kg > race_weights[b.exercise_id] * 1.2:
            out.append(Violation("over_race_weight", week, f"{where}: {b.label} is well over race weight."))
        if b.exercise_id == "run" and b.target_pace_s_km is not None and not pace_ok:
            out.append(Violation("pace_without_basis", week,
                                 f"{where}: a pace target with no time goal or benchmark; use effort."))
        if b.exercise_id is not None and b.exercise_id not in CATALOG:
            out.append(Violation("unknown_exercise", week, f"{where}: unknown exercise {b.exercise_id}."))

    ids = [b.exercise_id for b in s.blocks if b.exercise_id and b.exercise_id not in REPEATABLE]
    if len(ids) != len(set(ids)):
        out.append(Violation("duplicate_exercise", week, f"{where} has the same exercise twice."))

    if strict and s.type != "rest":
        if not s.blocks:
            out.append(Violation("no_steps", week, f"{where} has no steps."))
        if not (s.rationale or "").strip():
            out.append(Violation("no_description", week, f"{where} has no description."))
        if s.kind == "run":
            total = step_minutes(s)
            if total is not None and s.target_minutes and abs(total - s.target_minutes) > max(5, 0.25 * s.target_minutes):
                out.append(Violation("steps_dont_add_up", week,
                                     f"{where}: steps add up to {total:.0f} min, session is {s.target_minutes} min."))
    return out
