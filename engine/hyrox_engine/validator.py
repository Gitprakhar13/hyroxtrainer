"""Guardrail validator: every plan, template or AI, must pass before it is
saved (architecture doc, "Validate (rules)")."""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass

from .config import DEFAULT_CONFIG, RuleConfig
from .model import HARD_RUN_TYPES, Week
from .skeleton import PlanRequest
from .templates import Allowed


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


def validate(req: PlanRequest, weeks: list[Week], config: RuleConfig = DEFAULT_CONFIG) -> list[Violation]:
    out: list[Violation] = []
    cap = config.tier(req.tier).max_weekly_load_increase
    allowed = Allowed(req.constraints)
    days_allowed = req.days_per_week or config.tier(req.tier).default_days_per_week
    taper = {w.number for w in weeks if w.phase == "taper"}

    for i, week in enumerate(weeks):
        # S3: weekly load rise capped by tier.
        if not week.is_deload and week.number not in taper:
            prev = comparable_previous(weeks, i, taper)
            if prev and prev.planned_load and week.planned_load > prev.planned_load * (1 + cap) + 1:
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
            for b in s.blocks:
                if b.exercise_id and not allowed.ok(b.exercise_id):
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
