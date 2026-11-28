"""Race format: 8 x (1 km run + station), Roxzone transitions about 700 m."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class Station:
    number: int
    exercise_id: str
    name: str
    work: str


STATIONS: tuple[Station, ...] = (
    Station(1, "skierg", "SkiErg", "1,000 m"),
    Station(2, "sled_push", "Sled push", "50 m"),
    Station(3, "sled_pull", "Sled pull", "50 m"),
    Station(4, "burpee_broad_jump", "Burpee broad jumps", "80 m"),
    Station(5, "row", "Row", "1,000 m"),
    Station(6, "farmers_carry", "Farmers carry", "200 m"),
    Station(7, "sandbag_lunges", "Sandbag lunges", "100 m"),
    Station(8, "wall_balls", "Wall balls", "100 reps"),
)

# Station loads in kg by (division, weight_class). Sleds include the sled.
# Farmers carry is per hand. Wall balls: (ball kg, target height m).
_WEIGHTS = {
    ("open", "women"): {"sled_push": 102, "sled_pull": 78, "farmers_carry": 16, "sandbag_lunges": 10, "wall_balls": (4, 2.7)},
    ("open", "men"): {"sled_push": 152, "sled_pull": 103, "farmers_carry": 24, "sandbag_lunges": 20, "wall_balls": (6, 3.0)},
    ("pro", "women"): {"sled_push": 152, "sled_pull": 103, "farmers_carry": 24, "sandbag_lunges": 20, "wall_balls": (6, 2.7)},
    ("pro", "men"): {"sled_push": 202, "sled_pull": 153, "farmers_carry": 32, "sandbag_lunges": 30, "wall_balls": (9, 3.0)},
}


def station_weights(division: str, weight_class: str) -> dict:
    try:
        return dict(_WEIGHTS[(division, weight_class)])
    except KeyError as exc:
        raise ValueError(f"unknown division/weight class: {division}/{weight_class}") from exc
