"""Parse a plan.generate job payload (plain JSON) into a PlanRequest."""

from __future__ import annotations

from datetime import date

from .prediction import Benchmarks
from .skeleton import Athlete, Constraints, PlanRequest
from .targets import PastSplits


def _date(v: str | None) -> date | None:
    return date.fromisoformat(v) if v else None


def parse_benchmarks(bench: dict | None) -> Benchmarks:
    bench = bench or {}
    return Benchmarks(
        one_km_s=bench.get("one_km_s"),
        five_km_s=bench.get("five_km_s"),
        stations_s={int(k): int(v) for k, v in (bench.get("stations_s") or {}).items()},
    )


def parse_splits(splits: dict | None) -> PastSplits | None:
    return PastSplits(tuple(splits["runs"]), tuple(splits["stations"]), splits["roxzone"]) if splits else None


def parse_request(d: dict) -> PlanRequest:
    splits = d.get("past_splits")
    bench = d.get("benchmarks") or {}
    cons = d.get("constraints") or {}
    ath = d.get("athlete") or {}
    return PlanRequest(
        start_date=date.fromisoformat(d["start_date"]),
        tier=d["tier"],
        goal_type=d.get("goal_type", "finish"),
        goal_seconds=d.get("goal_seconds"),
        race_date=_date(d.get("race_date")),
        format=d.get("format", "singles"),
        division=d.get("division", "open"),
        weight_class=d.get("weight_class", "men"),
        days_per_week=d.get("days_per_week"),
        max_session_minutes=d.get("max_session_minutes", 90),
        past_splits=parse_splits(splits),
        benchmarks=parse_benchmarks(bench),
        constraints=Constraints(
            avoid_body_areas=frozenset(cons.get("avoid_body_areas", [])),
            avoid_exercises=frozenset(cons.get("avoid_exercises", [])),
            intensity_cap=cons.get("intensity_cap"),
        ),
        athlete=Athlete(
            experience=ath.get("experience"),
            age=ath.get("age"),
            height_cm=ath.get("height_cm"),
            weight_kg=ath.get("weight_kg"),
            sex=ath.get("sex"),
        ),
        work_split=d.get("work_split", 0.5),
        relay_rounds=tuple(d.get("relay_rounds", (1, 2))),
    )
