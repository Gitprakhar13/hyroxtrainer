"""Warm-up days: a plan made mid-week starts its first full week on the
next Monday. The days in between get short, easy sessions (mobility and
stretching, an easy walk or jog) so a new athlete can start right away
without adding load to week 1. Rule-built for every plan, including the
ones Gemini writes, and kept out of week-to-week validation: they are
stored with week 1 but dated before its Monday."""

from __future__ import annotations

from datetime import date, timedelta

from .model import Block, Session
from .skeleton import PlanRequest, running_level
from .templates import Allowed, _block

WARMUP_TITLE_MOBILITY = "Warm-up: mobility and stretching"
WARMUP_TITLE_MOVE = "Warm-up: easy walk and stretch"


def _stretching() -> list[Block]:
    return [
        Block("Cat-cow and thoracic rotations", "mobility", sets=2, reps=8, target_rpe=1,
              notes="Slow and controlled; breathe out as you rotate."),
        Block("Hip flexor stretch", "mobility", sets=2, duration_s=45, target_rpe=1,
              notes="Each side. Squeeze the glute of the back leg."),
        Block("Hamstring and calf stretch", "mobility", sets=2, duration_s=45, target_rpe=1,
              notes="Each side. Ease in; no bouncing."),
        Block("Glute bridge", "mobility", sets=2, reps=12, target_rpe=2,
              notes="Pause for a second at the top."),
        Block("Ankle rocks and deep squat hold", "mobility", sets=2, duration_s=45, target_rpe=2,
              notes="Hold a counter if you need to; heels stay down."),
    ]


def _mobility_session(day: date) -> Session:
    return Session(
        day, "recovery", WARMUP_TITLE_MOBILITY, 20, 2,
        "Your first full week starts Monday. Until then, 20 minutes of mobility and stretching opens up "
        "your hips, ankles and upper back for running, lunges and wall balls.",
        _stretching())


def _move_session(day: date, req: PlanRequest, allowed: Allowed) -> Session:
    runner = running_level(req) == "runner"
    if runner:
        move = _block(allowed, "run", "Easy jog", duration_s=15 * 60, target_rpe=3,
                      notes="Conversational pace: you can speak in full sentences.")
    else:
        move = _block(allowed, "run", "Brisk walk", duration_s=15 * 60, target_rpe=2,
                      notes="Walk tall at a pace that warms you up but never leaves you out of breath.")
    blocks = [b for b in [move] if b is not None] + _stretching()[1:3]
    return Session(
        day, "recovery", WARMUP_TITLE_MOVE if not runner else "Warm-up: easy jog and stretch", 25, 2,
        "An easy start before week 1: get moving, then stretch the legs that will carry you through the race.",
        blocks)


def warmup_sessions(req: PlanRequest, first_monday: date) -> list[Session]:
    """Sessions for the days from the start date up to the first Monday
    (at most six days; none when the plan starts on a Monday or later)."""
    days = (first_monday - req.start_date).days
    if not 1 <= days <= 6:
        return []
    allowed = Allowed(req.constraints)
    out: list[Session] = []
    for i in range(days):
        day = req.start_date + timedelta(days=i)
        before_monday = days - i  # 1 is the Sunday before week 1
        if before_monday == 1:
            # Fresh legs for Monday: stretching only.
            out.append(_mobility_session(day))
        elif i % 3 == 0:
            out.append(_move_session(day, req, allowed))
        elif i % 3 == 1:
            out.append(_mobility_session(day))
        # i % 3 == 2: rest day
    return out
