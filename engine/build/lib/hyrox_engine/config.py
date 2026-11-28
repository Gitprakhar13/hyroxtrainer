"""Tunable thresholds. All values are [Guess] starting points from the plan
rules doc, to be reviewed by a certified coach before public release.
Stored in the database as RuleConfig rows in step 3; versioned by `version`.
"""

from __future__ import annotations

from dataclasses import dataclass, field

ENGINE_VERSION = "engine-0.1.0"


@dataclass(frozen=True)
class TierConfig:
    run_share: float
    station_share: float
    roxzone_share: float
    max_weekly_load_increase: float  # S3 cap
    sim_every_n_weeks: int  # Hyrox simulations per block
    default_days_per_week: int


@dataclass(frozen=True)
class RuleConfig:
    version: str = "rules-2026-11-28"
    # Default split when the athlete has no past splits (doc: 52/40/8).
    tiers: dict[str, TierConfig] = field(default_factory=lambda: {
        "finisher": TierConfig(0.48, 0.42, 0.10, 0.05, 4, 4),
        "racer": TierConfig(0.55, 0.38, 0.07, 0.10, 2, 5),
    })
    # Share of station time per station, in race order (doc, "Station budget").
    station_shares: tuple[float, ...] = (0.13, 0.11, 0.13, 0.14, 0.14, 0.06, 0.13, 0.16)
    # Runs fade through the race: run 1 x0.96 ... run 8 x1.04.
    run_fade_first: float = 0.96
    run_fade_last: float = 1.04
    # Race km pace = fresh 1 km pace + this many seconds.
    compromised_run_penalty_s: int = 25
    # Easy pace = average race km pace + this many seconds.
    easy_pace_offset_s: int = 75
    # Deload every Nth week, volume multiplied by this.
    deload_every: int = 4
    deload_factor: float = 0.6
    # Taper: last weeks before race, volume multipliers (last week last).
    taper_factors: tuple[float, ...] = (0.7, 0.5)
    # Default block length when no race is booked.
    default_weeks_without_race: int = 12
    min_weeks: int = 4
    max_weeks: int = 30
    # Weekly load ramp target when not capped (build weeks).
    base_weekly_ramp: float = 0.05
    # Volume stops rising at this multiple of week 1, and holds in peak.
    max_volume_multiplier: float = 1.4
    max_ai_retries: int = 2
    # A week may always add this much load (minutes x RPE) over the last
    # normal week, so low-volume beginners can still build: 60 is 15 min
    # of easy running [Guess].
    load_rise_floor: int = 60

    def tier(self, name: str) -> TierConfig:
        return self.tiers[name]


DEFAULT_CONFIG = RuleConfig()
