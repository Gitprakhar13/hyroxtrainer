"""Exercise catalog, mirrored from the plans.exercises seed in
supabase/migrations/20261128000600_plans.sql (a test keeps them in sync)."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class Exercise:
    id: str
    name: str
    station: int | None
    body_areas: frozenset[str]
    substitutes: tuple[str, ...]


def _e(id: str, name: str, station: int | None, areas: str, subs: str) -> Exercise:
    return Exercise(id, name, station,
                    frozenset(a for a in areas.split(",") if a),
                    tuple(s for s in subs.split(",") if s))


CATALOG: dict[str, Exercise] = {e.id: e for e in [
    _e("skierg", "SkiErg", 1, "shoulders,back,core", "row,bike"),
    _e("sled_push", "Sled push", 2, "legs,knees,shoulders", "leg_press,bike"),
    _e("sled_pull", "Sled pull", 3, "back,arms,legs", "cable_row,row"),
    _e("burpee_broad_jump", "Burpee broad jumps", 4, "legs,knees,shoulders,wrists", "burpee,bike"),
    _e("row", "Row", 5, "back,legs,arms", "skierg,bike"),
    _e("farmers_carry", "Farmers carry", 6, "grip,back,core", "suitcase_hold"),
    _e("sandbag_lunges", "Sandbag lunges", 7, "legs,knees,hips", "split_squat,step_up,bike"),
    _e("wall_balls", "Wall balls", 8, "legs,knees,shoulders", "goblet_squat,db_thruster"),
    _e("run", "Run", None, "legs,knees,ankles,hips", "bike,row"),
    _e("bike", "Bike", None, "legs", "row"),
    _e("back_squat", "Back squat", None, "legs,knees,back", "goblet_squat,leg_press"),
    _e("romanian_deadlift", "Romanian deadlift", None, "hamstrings,back", "hip_thrust"),
    _e("goblet_squat", "Goblet squat", None, "legs,knees", "leg_press"),
    _e("split_squat", "Split squat", None, "legs,knees", "leg_press"),
    _e("step_up", "Step up", None, "legs,knees", "leg_press"),
    _e("leg_press", "Leg press", None, "legs", ""),
    _e("hip_thrust", "Hip thrust", None, "hips,hamstrings", ""),
    _e("pull_up", "Pull up", None, "back,arms,shoulders", "cable_row"),
    _e("cable_row", "Cable row", None, "back,arms", ""),
    _e("push_press", "Push press", None, "shoulders,legs", "db_press"),
    _e("db_press", "Dumbbell press", None, "shoulders", ""),
    _e("db_thruster", "Dumbbell thruster", None, "legs,shoulders", "goblet_squat"),
    _e("burpee", "Burpee", None, "legs,shoulders,wrists", "bike"),
    _e("suitcase_hold", "Suitcase hold", None, "grip,core", ""),
    _e("plank", "Plank", None, "core", ""),
    _e("mobility", "Mobility", None, "", ""),
]}

STATION_EXERCISES: dict[int, str] = {e.station: e.id for e in CATALOG.values() if e.station}
