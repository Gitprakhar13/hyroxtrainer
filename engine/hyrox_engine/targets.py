"""Goal-time model: split a goal time into a budget for 8 runs, 8 stations
and Roxzone (plan rules doc, "Goal-time model")."""

from __future__ import annotations

from dataclasses import dataclass, asdict

from .config import DEFAULT_CONFIG, RuleConfig


@dataclass(frozen=True)
class PastSplits:
    """Splits from one of the athlete's own past races, in seconds."""
    runs: tuple[int, ...]
    stations: tuple[int, ...]
    roxzone: int

    def __post_init__(self) -> None:
        if len(self.runs) != 8 or len(self.stations) != 8:
            raise ValueError("past splits need 8 runs and 8 stations")
        if min(self.runs) <= 0 or min(self.stations) <= 0 or self.roxzone < 0:
            raise ValueError("past splits must be positive")

    @property
    def total(self) -> int:
        return sum(self.runs) + sum(self.stations) + self.roxzone


@dataclass(frozen=True)
class Shares:
    run: float
    station: float
    roxzone: float
    # Per-run share of run time and per-station share of station time.
    per_run: tuple[float, ...]
    per_station: tuple[float, ...]
    source: str  # athlete_splits | tier_default


@dataclass(frozen=True)
class SegmentTargets:
    goal_seconds: int
    run_seconds: tuple[int, ...]
    station_seconds: tuple[int, ...]
    roxzone_seconds: int
    split_source: str

    @property
    def run_total(self) -> int:
        return sum(self.run_seconds)

    @property
    def station_total(self) -> int:
        return sum(self.station_seconds)

    @property
    def average_run_pace_s_km(self) -> float:
        return self.run_total / 8

    def to_dict(self) -> dict:
        d = asdict(self)
        d["run_seconds"] = list(self.run_seconds)
        d["station_seconds"] = list(self.station_seconds)
        return d


def fade_factors(config: RuleConfig = DEFAULT_CONFIG) -> tuple[float, ...]:
    """Run k pace multiplier, from first to last in even steps (mean 1.0)."""
    a, b = config.run_fade_first, config.run_fade_last
    return tuple(a + (b - a) * k / 7 for k in range(8))


def shares_for(tier: str, past_splits: PastSplits | None = None,
               config: RuleConfig = DEFAULT_CONFIG) -> Shares:
    """The athlete's own split shares come first; tier defaults otherwise."""
    if past_splits is not None:
        total = past_splits.total
        run_total = sum(past_splits.runs)
        station_total = sum(past_splits.stations)
        return Shares(
            run=run_total / total,
            station=station_total / total,
            roxzone=past_splits.roxzone / total,
            per_run=tuple(r / run_total for r in past_splits.runs),
            per_station=tuple(s / station_total for s in past_splits.stations),
            source="athlete_splits",
        )
    t = config.tier(tier)
    fades = fade_factors(config)
    return Shares(
        run=t.run_share,
        station=t.station_share,
        roxzone=t.roxzone_share,
        per_run=tuple(f / 8 for f in fades),
        per_station=config.station_shares,
        source="tier_default",
    )


def _distribute(total: int, weights: tuple[float, ...]) -> tuple[int, ...]:
    """Split an integer total by weights, keeping the exact sum."""
    raw = [total * w / sum(weights) for w in weights]
    out = [int(x) for x in raw]
    remainder = total - sum(out)
    # Give leftover seconds to the largest fractional parts.
    order = sorted(range(len(raw)), key=lambda i: raw[i] - out[i], reverse=True)
    for i in order[:remainder]:
        out[i] += 1
    return tuple(out)


def segment_targets(goal_seconds: int, tier: str, past_splits: PastSplits | None = None,
                    config: RuleConfig = DEFAULT_CONFIG) -> SegmentTargets:
    if not 2400 <= goal_seconds <= 14400:
        raise ValueError("goal time must be between 40 minutes and 4 hours")
    s = shares_for(tier, past_splits, config)
    run_total, station_total, rox = _distribute(goal_seconds, (s.run, s.station, s.roxzone))
    return SegmentTargets(
        goal_seconds=goal_seconds,
        run_seconds=_distribute(run_total, s.per_run),
        station_seconds=_distribute(station_total, s.per_station),
        roxzone_seconds=rox,
        split_source=s.source,
    )
