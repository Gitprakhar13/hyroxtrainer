"""Program changes: rebuild the weeks ahead of an existing plan from its
original request plus an adjustment (fewer or more days, a lower or higher
volume). Past and current weeks never change; the same skeleton keeps the
phases, deloads and taper where they were."""

from __future__ import annotations

from dataclasses import replace
from datetime import date

from .config import DEFAULT_CONFIG, RuleConfig
from .generator import enforce_load_cap, resolve_goal
from .model import Week
from .skeleton import PlanRequest, build_skeleton
from .targets import segment_targets
from .templates import build_weeks
from .validator import Violation, validate


class RebuildError(ValueError):
    pass


def rebuild_from(req: PlanRequest, from_date: date, volume_factor: float = 1.0,
                 days_per_week: int | None = None,
                 config: RuleConfig = DEFAULT_CONFIG) -> list[Week]:
    """Weeks starting on or after from_date (a Monday), rebuilt.

    volume_factor scales every non-taper week from from_date on. The rebuilt
    plan is validated as a whole (load cap across the boundary included);
    if raising the load breaks the cap, the factor steps down toward 1."""
    if days_per_week is not None:
        req = replace(req, days_per_week=days_per_week)
    goal = resolve_goal(req, config)
    targets = segment_targets(goal, req.tier, req.past_splits, config) if goal else None
    sk = build_skeleton(req, config)
    first = next((w for w in range(1, sk.weeks + 1)
                  if sk.start_date.toordinal() + 7 * (w - 1) >= from_date.toordinal()), None)
    if first is None:
        raise RebuildError("no weeks left to rebuild")

    errors: list[Violation] = []
    factor = volume_factor
    def scale(w: int, f: float) -> float:
        # Lower loads apply at once; higher loads phase in over 3 weeks so
        # the weekly rise stays under the tier's cap (S3).
        if f <= 1.0:
            return f
        return 1 + (f - 1) * min(1.0, (w - first + 1) / 3)

    for _ in range(6):
        mult = {w: (round(m * scale(w, factor), 3) if w >= first and w not in sk.taper_weeks else m)
                for w, m in sk.multipliers.items()}
        weeks = build_weeks(req, replace(sk, multipliers=mult), targets, config)
        enforce_load_cap(req, weeks, config)
        errors = validate(req, weeks, config)
        if not errors:
            return [w for w in weeks if w.number >= first]
        if factor <= 1.0:
            break
        factor = max(1.0, round(factor - 0.02, 3))
    raise RebuildError(f"rebuilt plan failed validation: {[e.to_dict() for e in errors]}")
