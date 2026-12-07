"""Predicted race time from benchmarks, and the gap to the goal per segment
(plan rules doc, "Predicted time from benchmarks")."""

from __future__ import annotations

from dataclasses import dataclass, field

from .config import DEFAULT_CONFIG, RuleConfig
from .targets import PastSplits, SegmentTargets, shares_for


@dataclass(frozen=True)
class Benchmarks:
    one_km_s: int | None = None          # fresh 1 km time trial
    five_km_s: int | None = None          # 5 km run, used if no 1 km test
    stations_s: dict[int, int] = field(default_factory=dict)  # station number -> seconds

    def fresh_km_pace(self) -> float | None:
        if self.one_km_s:
            return float(self.one_km_s)
        if self.five_km_s:
            # A fresh 1 km is about 15 s faster than average 5 km pace [Guess].
            return self.five_km_s / 5 - 15
        return None


@dataclass(frozen=True)
class Prediction:
    total_seconds: int
    run_seconds: tuple[int, ...]
    station_seconds: tuple[int, ...]
    roxzone_seconds: int
    # Predicted minus target; positive means time to find.
    gap_seconds: int | None
    run_gap_seconds: int | None
    station_gap_seconds: tuple[int, ...] | None
    estimated_stations: tuple[int, ...]  # stations with no benchmark

    def to_dict(self) -> dict:
        return {
            "total_seconds": self.total_seconds,
            "run_seconds": list(self.run_seconds),
            "station_seconds": list(self.station_seconds),
            "roxzone_seconds": self.roxzone_seconds,
            "gap_seconds": self.gap_seconds,
            "run_gap_seconds": self.run_gap_seconds,
            "station_gap_seconds": list(self.station_gap_seconds) if self.station_gap_seconds else None,
            "estimated_stations": list(self.estimated_stations),
        }


def predict(benchmarks: Benchmarks, tier: str, targets: SegmentTargets | None = None,
            past_splits: PastSplits | None = None,
            config: RuleConfig = DEFAULT_CONFIG) -> Prediction | None:
    """None when there is no running benchmark to build on."""
    fresh = benchmarks.fresh_km_pace()
    if fresh is None:
        return None
    s = shares_for(tier, past_splits, config)
    race_pace = fresh + config.compromised_run_penalty_s
    run_total = race_pace * 8
    runs = tuple(round(run_total * w) for w in s.per_run)
    # Untested stations: estimate from the run total and the split shares.
    station_total_est = run_total * s.station / s.run
    stations = []
    estimated = []
    for i in range(8):
        n = i + 1
        if n in benchmarks.stations_s:
            stations.append(int(benchmarks.stations_s[n]))
        else:
            stations.append(round(station_total_est * s.per_station[i]))
            estimated.append(n)
    rox = round(run_total * s.roxzone / s.run)
    total = sum(runs) + sum(stations) + rox

    gap = run_gap = station_gap = None
    if targets is not None:
        gap = total - targets.goal_seconds
        run_gap = sum(runs) - targets.run_total
        station_gap = tuple(p - t for p, t in zip(stations, targets.station_seconds))
    return Prediction(total, runs, tuple(stations), rox, gap, run_gap, station_gap, tuple(estimated))


def suggested_finish_time(benchmarks: Benchmarks, tier: str,
                          config: RuleConfig = DEFAULT_CONFIG) -> int | None:
    """A Finisher's default goal: the predicted time, rounded up to 5 minutes."""
    p = predict(benchmarks, tier, config=config)
    if p is None:
        return None
    return -(-p.total_seconds // 300) * 300


def reprice(request: dict, five_km_s: int, stored_targets: dict | None = None,
            config: RuleConfig = DEFAULT_CONFIG) -> tuple[dict, "SegmentTargets | None", "Prediction | None"]:
    """A new 5 km time for an existing plan: the plan request with the new
    benchmark, the targets (the stored ones if the goal already has some,
    else from the goal or a Finisher's suggested time) and the new
    prediction. The plan's sessions are left as they are."""
    from .requests import parse_benchmarks, parse_splits
    from .targets import segment_targets as make_targets

    if not 600 <= five_km_s <= 7200:
        raise ValueError("5 km time must be between 10 and 120 minutes")
    req = dict(request)
    bench = dict(req.get("benchmarks") or {})
    bench["five_km_s"] = int(five_km_s)
    req["benchmarks"] = bench
    tier = req["tier"]
    benchmarks = parse_benchmarks(bench)
    splits = parse_splits(req.get("past_splits"))
    if stored_targets:
        targets = SegmentTargets(
            goal_seconds=sum(stored_targets["run_seconds"]) + sum(stored_targets["station_seconds"])
            + stored_targets["roxzone_seconds"],
            run_seconds=tuple(stored_targets["run_seconds"]),
            station_seconds=tuple(stored_targets["station_seconds"]),
            roxzone_seconds=stored_targets["roxzone_seconds"],
            split_source=stored_targets["split_source"])
    else:
        goal = req.get("goal_seconds") or suggested_finish_time(benchmarks, tier, config)
        targets = make_targets(goal, tier, splits, config) if goal else None
    return req, targets, predict(benchmarks, tier, targets, splits, config)
