"""Where an athlete starts and how fast they build, by running level
(skeleton.running_level). Used by the rule plan (the fallback when Gemini
can't write one) and by the guardrails that check Gemini's plans. All values
are [Guess] starting points for coach review, after common couch-to-5K
progressions.

A beginner starts with jog/walk intervals and reaches 30 minutes non-stop
around week 11; a novice starts with 20 minutes non-stop; a runner starts
with the regular template.
"""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class RunWalk:
    jog_s: int
    walk_s: int
    rounds: int

    @property
    def minutes(self) -> int:
        """Session length: 5 min brisk walk each side plus the rounds."""
        return 10 + round(self.rounds * (self.jog_s + self.walk_s) / 60)


# Beginner jog/walk weeks 1 to 8 (week 4 and 8 lighter).
BEGINNER_RUN_WALK: dict[int, RunWalk] = {
    1: RunWalk(60, 90, 8),
    2: RunWalk(90, 90, 8),
    3: RunWalk(150, 90, 6),
    4: RunWalk(120, 90, 6),
    5: RunWalk(240, 90, 5),
    6: RunWalk(360, 90, 4),
    7: RunWalk(480, 120, 3),
    8: RunWalk(600, 120, 2),
}
# Non-stop easy running from here, by level: first week's minutes.
CONTINUOUS_START = {"beginner": (9, 20), "novice": (1, 30)}
CONTINUOUS_GROWTH_MIN = 5  # minutes added every other week [Guess]

# Weeks with no session above this RPE, by level.
EASY_START_WEEKS = {"beginner": 4, "novice": 2, "runner": 0}
EASY_START_MAX_RPE = 7
# Hard running (intervals, tempo) only from this week, by level.
HARD_RUNNING_FROM = {"beginner": 13, "novice": 5, "runner": 1}
# Heavy, low-rep barbell lifts only from this week, by level.
HEAVY_LIFTS_FROM = {"beginner": 9, "novice": 5, "runner": 1}
HEAVY_LIFTS = frozenset({"back_squat", "deadlift", "push_press"})
# Share of race weight for sleds and carries before the last third of the plan.
EARLY_STATION_LOAD = {"beginner": 0.5, "novice": 0.75, "runner": 1.0}


def run_walk(level: str, week: int) -> RunWalk | None:
    if level != "beginner":
        return None
    return BEGINNER_RUN_WALK.get(week)


def continuous_cap_minutes(level: str, week: int) -> int | None:
    """Longest non-stop easy run for this week, or None for no cap."""
    start = CONTINUOUS_START.get(level)
    if start is None:
        return None
    first_week, minutes = start
    if week < first_week:
        return 0
    every = 2 if level == "beginner" else 1
    return minutes + CONTINUOUS_GROWTH_MIN * ((week - first_week) // every)


def station_load_share(level: str, week: int, total_weeks: int) -> float:
    if week > total_weeks * 2 / 3:
        return 1.0
    return EARLY_STATION_LOAD.get(level, 1.0)
