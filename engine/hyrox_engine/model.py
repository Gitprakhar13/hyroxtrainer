"""The generated plan tree: Phase > Week > Session > Block. Mirrors the
plans.* tables so the Core API can store it as is."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date

SESSION_KINDS = {
    "easy_run": "run", "long_run": "run", "intervals": "run", "tempo": "run",
    "compromised_run": "stations", "hyrox_sim": "stations", "station_skill": "stations",
    "strength": "strength", "recovery": "recovery", "rest": "rest",
}

HARD_RUN_TYPES = {"intervals", "tempo", "compromised_run", "hyrox_sim"}


@dataclass
class Block:
    label: str
    exercise_id: str | None = None
    sets: int | None = None
    reps: int | None = None
    distance_m: int | None = None
    duration_s: int | None = None
    load_kg: float | None = None
    target_pace_s_km: int | None = None
    target_rpe: int | None = None
    notes: str | None = None


@dataclass
class Session:
    scheduled_on: date
    type: str
    title: str
    target_minutes: int
    target_rpe: int | None
    rationale: str
    blocks: list[Block] = field(default_factory=list)
    is_key: bool = False

    @property
    def kind(self) -> str:
        return SESSION_KINDS[self.type]

    @property
    def load(self) -> int:
        return self.target_minutes * (self.target_rpe or 0)


@dataclass
class Week:
    number: int
    start_date: date
    phase: str
    is_deload: bool
    sessions: list[Session] = field(default_factory=list)

    @property
    def planned_load(self) -> int:
        return sum(s.load for s in self.sessions)


@dataclass
class Phase:
    type: str
    first_week: int
    last_week: int
    focus: str


def to_jsonable(obj):
    """dataclasses and dates -> plain JSON types."""
    if isinstance(obj, date):
        return obj.isoformat()
    if isinstance(obj, (list, tuple)):
        return [to_jsonable(x) for x in obj]
    if isinstance(obj, dict):
        return {k: to_jsonable(v) for k, v in obj.items()}
    if hasattr(obj, "__dataclass_fields__"):
        d = {k: to_jsonable(getattr(obj, k)) for k in obj.__dataclass_fields__}
        if isinstance(obj, Session):
            d["kind"] = obj.kind
            d["load"] = obj.load
        if isinstance(obj, Week):
            d["planned_load"] = obj.planned_load
        return d
    return obj
