"""Running levels: a beginner starts with jog/walk, and the rule plan stays
valid for every combination of level, schedule, race date and injury."""

from datetime import date, timedelta
import itertools

import pytest

from hyrox_engine.generator import generate_plan
from hyrox_engine.prediction import Benchmarks
from hyrox_engine.requests import parse_request
from hyrox_engine.skeleton import Athlete, Constraints, PlanRequest, running_level
from hyrox_engine.validator import validate

START = date(2026, 11, 30)


def beginner(**kw):
    base = dict(start_date=START, tier="finisher", race_date=date(2027, 6, 5), days_per_week=4,
                max_session_minutes=75, athlete=Athlete("first_race", 36, 180, 86, "men"))
    base.update(kw)
    return PlanRequest(**base)


def test_levels_from_intake():
    assert running_level(beginner()) == "beginner"
    assert running_level(beginner(benchmarks=Benchmarks(five_km_s=38 * 60))) == "beginner"
    assert running_level(beginner(benchmarks=Benchmarks(five_km_s=32 * 60))) == "novice"
    assert running_level(beginner(athlete=Athlete("some_races"))) == "novice"
    assert running_level(beginner(benchmarks=Benchmarks(five_km_s=24 * 60))) == "runner"
    sore = Constraints(avoid_body_areas=frozenset({"knees"}))
    assert running_level(beginner(benchmarks=Benchmarks(five_km_s=24 * 60), constraints=sore)) == "novice"


def test_beginner_day_one_is_jog_walk_not_a_40_minute_run():
    plan = generate_plan(beginner())
    day1 = plan.weeks[0].sessions[0]
    assert day1.title == "Jog/walk intervals" and day1.target_minutes == 30
    jog = next(b for b in day1.blocks if b.exercise_id == "run")
    assert (jog.sets, jog.duration_s, jog.target_pace_s_km) == (8, 60, None)
    assert "Walk 90 s after each jog" in jog.notes
    assert "8 rounds" in day1.rationale
    # No hard running, no heavy lifts, nothing above RPE 7 in the first month.
    for w in plan.weeks[:4]:
        for s in w.sessions:
            assert s.type not in ("intervals", "tempo", "compromised_run", "hyrox_sim")
            assert (s.target_rpe or 0) <= 7
            assert not {b.exercise_id for b in s.blocks} & {"back_squat", "deadlift", "push_press"}


def test_beginner_runs_non_stop_after_jog_walk_and_lifts_light_sleds_early():
    plan = generate_plan(beginner())
    week9 = plan.weeks[8]
    easy = next(s for s in week9.sessions if s.type == "easy_run")
    assert easy.title == "Easy run" and easy.target_minutes <= 25
    sleds = [b for w in plan.weeks[:17] for s in w.sessions for b in s.blocks if b.exercise_id == "sled_push"]
    assert all(b.load_kg <= 76 for b in sleds)


def test_knees_keep_running_without_paces_or_bike_swaps():
    plan = generate_plan(beginner(constraints=Constraints(avoid_body_areas=frozenset({"knees"}))))
    runs = [s for w in plan.weeks for s in w.sessions if s.kind == "run"]
    assert all(any(b.exercise_id == "run" for b in s.blocks) for s in runs)
    assert not any(b.target_pace_s_km for s in runs for b in s.blocks)


def test_intake_athlete_is_parsed():
    req = parse_request({"start_date": "2026-11-30", "tier": "finisher",
                         "athlete": {"experience": "first_race", "age": 36, "weight_kg": 86, "sex": "men"}})
    assert req.athlete.age == 36 and req.athlete.experience == "first_race"


@pytest.mark.parametrize("tier,days,weeks_out,five_k,injury,minutes", list(itertools.product(
    ["finisher", "racer"], [3, 4, 5, 6], [None, 3, 8, 16, 27, 40], [None, 38 * 60, 32 * 60, 22 * 60],
    [None, "knees", "back"], [45, 60, 90])))
def test_rule_plan_is_valid_everywhere(tier, days, weeks_out, five_k, injury, minutes):
    race = START + timedelta(weeks=weeks_out) - timedelta(days=2) if weeks_out else None
    req = PlanRequest(start_date=START, tier=tier, race_date=race, days_per_week=days,
                      max_session_minutes=minutes, goal_type="target" if tier == "racer" else "finish",
                      goal_seconds=6000 if tier == "racer" else None,
                      benchmarks=Benchmarks(five_km_s=five_k),
                      constraints=Constraints(avoid_body_areas=frozenset({injury}) if injury else frozenset()))
    plan = generate_plan(req)  # raises if the rule plan breaks a guardrail
    assert validate(req, plan.weeks) == []
