import json
import re
import subprocess
import sys
from dataclasses import replace
from datetime import date, timedelta
from pathlib import Path

import pytest

from hyrox_engine.coaching import HELD, WEIGHTED
from hyrox_engine import Benchmarks, DEFAULT_CONFIG, RuleConfig, generate_plan, predict, segment_targets, validate
from hyrox_engine.exercises import CATALOG
from hyrox_engine.model import HARD_RUN_TYPES
from hyrox_engine.requests import parse_request
from hyrox_engine.skeleton import Constraints, PlanRequest, build_skeleton, split_phases
from hyrox_engine.targets import PastSplits, fade_factors

START = date(2026, 11, 30)  # a Monday
RACE = date(2027, 3, 13)  # a Saturday, 15 weeks out


def racer(**kw) -> PlanRequest:
    base = dict(start_date=START, tier="racer", goal_type="target", goal_seconds=5400,
                race_date=RACE, benchmarks=Benchmarks(one_km_s=240))
    base.update(kw)
    return PlanRequest(**base)


# --- Goal-time model ---------------------------------------------------------

def test_doc_example_split_at_1_30():
    """Plan rules doc: 52/40/8 at 1:30 gives runs 46:48, Roxzone 7:12,
    wall balls 5:46 and farmers carry 2:10."""
    from hyrox_engine.config import TierConfig
    cfg = RuleConfig(tiers={"racer": TierConfig(0.52, 0.40, 0.08, 0.10, 2, 5),
                            "finisher": DEFAULT_CONFIG.tiers["finisher"]})
    t = segment_targets(5400, "racer", config=cfg)
    assert t.run_total == 46 * 60 + 48
    assert t.roxzone_seconds == 7 * 60 + 12
    assert abs(t.station_seconds[7] - (5 * 60 + 46)) <= 1
    assert abs(t.station_seconds[5] - (2 * 60 + 10)) <= 1
    assert t.run_total + t.station_total + t.roxzone_seconds == 5400


def test_runs_fade_and_sum_exactly():
    t = segment_targets(5555, "finisher")
    assert t.run_seconds[0] < t.run_seconds[-1]
    assert list(t.run_seconds) == sorted(t.run_seconds)
    assert t.run_total + t.station_total + t.roxzone_seconds == 5555
    f = fade_factors()
    assert f[0] == pytest.approx(0.96) and f[-1] == pytest.approx(1.04)


def test_tier_defaults_differ():
    fin = segment_targets(6000, "finisher")
    rac = segment_targets(6000, "racer")
    assert fin.run_total < rac.run_total
    assert fin.split_source == rac.split_source == "tier_default"


def test_athlete_splits_come_first():
    splits = PastSplits(runs=(300,) * 8, stations=(240, 200, 250, 300, 260, 110, 250, 330), roxzone=500)
    t = segment_targets(splits.total - 300, "racer", splits)
    assert t.split_source == "athlete_splits"
    # Same shape as the past race, 300 s faster overall.
    assert t.station_seconds[7] > t.station_seconds[5]
    assert t.run_total + t.station_total + t.roxzone_seconds == splits.total - 300


def test_goal_bounds():
    with pytest.raises(ValueError):
        segment_targets(1000, "racer")


# --- Prediction -------------------------------------------------------------

def test_prediction_uses_compromised_run_penalty_and_benchmarks():
    t = segment_targets(5400, "racer")
    p = predict(Benchmarks(one_km_s=240, stations_s={8: 300}), "racer", t)
    assert sum(p.run_seconds) == pytest.approx((240 + 25) * 8, abs=4)
    assert p.station_seconds[7] == 300
    assert 8 not in p.estimated_stations and 1 in p.estimated_stations
    assert p.gap_seconds == p.total_seconds - 5400


def test_prediction_from_5k_and_none_without_running():
    assert predict(Benchmarks(five_km_s=1500), "finisher") is not None
    assert predict(Benchmarks(), "finisher") is None


# --- Skeleton ---------------------------------------------------------------

def test_phases_cover_all_weeks_with_taper():
    phases = split_phases(15, has_race=True)
    assert [p.type for p in phases] == ["base", "build", "peak", "taper"]
    assert phases[0].first_week == 1 and phases[-1].last_week == 15
    assert phases[-1].last_week - phases[-1].first_week + 1 == 2
    for a, b in zip(phases, phases[1:]):
        assert b.first_week == a.last_week + 1


def test_short_plan_and_no_race():
    assert [p.type for p in split_phases(3, True)] == ["build", "taper"]
    no_race = build_skeleton(racer(race_date=None))
    assert no_race.weeks == DEFAULT_CONFIG.default_weeks_without_race
    assert not no_race.taper_weeks


def test_far_race_is_capped():
    sk = build_skeleton(racer(race_date=START + timedelta(weeks=60)))
    assert sk.weeks == DEFAULT_CONFIG.max_weeks


def test_deload_every_fourth_week_outside_taper():
    sk = build_skeleton(racer())
    assert {4, 8, 12} <= set(sk.deload_weeks)
    assert not set(sk.deload_weeks) & set(sk.taper_weeks)
    assert max(sk.multipliers.values()) <= DEFAULT_CONFIG.max_volume_multiplier


# --- Generated plans --------------------------------------------------------

@pytest.mark.parametrize("tier", ["finisher", "racer"])
@pytest.mark.parametrize("days", [3, 4, 5, 6])
def test_template_plans_always_validate(tier, days):
    req = racer(tier=tier, days_per_week=days)
    plan = generate_plan(req)
    assert plan.generator == "template"
    assert validate(req, plan.weeks) == []
    for w in plan.weeks:
        assert len(w.sessions) <= days
        assert all(s.scheduled_on < RACE for s in w.sessions)


def test_weekly_shape_and_hyrox_format():
    plan = generate_plan(racer(days_per_week=5))
    base_week = plan.weeks[0]
    types = [s.type for s in base_week.sessions]
    assert types.count("strength") == 2
    assert {"intervals", "long_run"} <= set(types)
    build_types = {s.type for w in plan.weeks if w.phase in ("build", "peak") for s in w.sessions}
    assert "compromised_run" in build_types and "hyrox_sim" in build_types
    assert "hyrox_sim" not in {s.type for w in plan.weeks if w.phase == "taper" for s in w.sessions}


def test_finisher_gets_fewer_sims_than_racer():
    def sims(tier):
        p = generate_plan(racer(tier=tier, days_per_week=4))
        return sum(s.type == "hyrox_sim" for w in p.weeks for s in w.sessions)
    assert sims("finisher") < sims("racer")


def test_strength_never_shares_a_day_with_hard_running():
    plan = generate_plan(racer(days_per_week=6))
    for w in plan.weeks:
        days = {}
        for s in w.sessions:
            days.setdefault(s.scheduled_on, set()).add(s.type)
        for types in days.values():
            assert not ("strength" in types and types & HARD_RUN_TYPES)


def test_paces_follow_goal():
    plan = generate_plan(racer())
    t = plan.targets
    intervals = next(s for w in plan.weeks for s in w.sessions if s.type == "intervals")
    repeat = next(b for b in intervals.blocks if b.sets)
    assert repeat.target_pace_s_km == round(t.average_run_pace_s_km) - 25


def test_knee_injury_removes_knee_movements_but_keeps_running():
    """Sore knees mean "train around it": the race is 8 km of running, so
    running stays (gentler, as a novice at most); loaded knee work goes."""
    req = racer(constraints=Constraints(avoid_body_areas=frozenset({"knees"})))
    plan = generate_plan(req)
    used = {b.exercise_id for w in plan.weeks for s in w.sessions for b in s.blocks}
    assert not used & {"back_squat", "sandbag_lunges", "wall_balls", "sled_push", "burpee_broad_jump"}
    assert "run" in used
    assert not any("low impact" in s.title for w in plan.weeks for s in w.sessions)


def test_explicit_no_running_swaps_runs_for_low_impact():
    req = racer(constraints=Constraints(avoid_exercises=frozenset({"run"})))
    plan = generate_plan(req)
    used = {b.exercise_id for w in plan.weeks for s in w.sessions for b in s.blocks}
    assert "run" not in used and "bike" in used
    assert any("low impact" in s.title for w in plan.weeks for s in w.sessions)


def test_intensity_cap_applies_everywhere():
    req = racer(constraints=Constraints(intensity_cap=6))
    plan = generate_plan(req)
    for w in plan.weeks:
        for s in w.sessions:
            assert (s.target_rpe or 0) <= 6
            assert all((b.target_rpe or 0) <= 6 for b in s.blocks)


def test_doubles_halves_station_work_and_pro_uses_pro_weights():
    singles = generate_plan(racer(days_per_week=4))
    doubles = generate_plan(racer(days_per_week=4, format="doubles", work_split=0.5, division="pro"))

    def first_sim(p):
        return next(s for w in p.weeks for s in w.sessions if s.type == "hyrox_sim")
    wb = lambda s: next(b for b in s.blocks if b.exercise_id == "wall_balls")
    sp = lambda s: next(b for b in s.blocks if b.exercise_id == "sled_push")
    s1, s2 = first_sim(singles), first_sim(doubles)
    if any(b.exercise_id == "wall_balls" for b in s1.blocks):
        assert wb(s2).reps == wb(s1).reps  # 0.5 split x 2 partners = same reps as practice dose
    if any(b.exercise_id == "sled_push" for b in s2.blocks):
        assert sp(s2).load_kg == 202


def test_finisher_without_time_goal_gets_suggested_time():
    req = racer(tier="finisher", goal_type="finish", goal_seconds=None)
    plan = generate_plan(req)
    assert plan.goal_seconds is not None and plan.goal_seconds % 300 == 0
    assert plan.targets is not None


def test_no_benchmarks_and_no_goal_still_builds_a_plan():
    req = racer(tier="finisher", goal_type="finish", goal_seconds=None, benchmarks=Benchmarks())
    plan = generate_plan(req)
    assert plan.targets is None and plan.prediction is None
    assert plan.weeks and validate(req, plan.weeks) == []


# --- AI step and fallback ----------------------------------------------------

class BadAI:
    name = "fake"
    model_version = "fake-1"

    def __init__(self, fix_on=None):
        self.calls = 0
        self.fix_on = fix_on

    def personalize(self, req, targets, weeks, errors):
        import copy
        self.calls += 1
        out = copy.deepcopy(weeks)
        if self.fix_on is None or self.calls < self.fix_on:
            out[1].sessions[0].target_minutes = 200  # breaks max length and load cap
        return out


def test_ai_output_is_validated_and_retried_then_falls_back():
    ai = BadAI()
    plan = generate_plan(racer(), personalizer=ai)
    assert ai.calls == DEFAULT_CONFIG.max_ai_retries + 1
    assert plan.generator == "template"
    assert all(not a["ok"] for a in plan.attempts)


def test_ai_output_accepted_when_valid():
    ai = BadAI(fix_on=2)
    plan = generate_plan(racer(), personalizer=ai)
    assert plan.generator == "ai:fake" and plan.model_version == "fake-1"
    assert [a["ok"] for a in plan.attempts] == [False, True]


def test_ai_exceptions_fall_back():
    class Broken:
        name, model_version = "broken", "x"

        def personalize(self, *a):
            raise TimeoutError
    plan = generate_plan(racer(), personalizer=Broken())
    assert plan.generator == "template"


# --- Serialisation, CLI and catalog -------------------------------------------

def test_json_request_roundtrip_and_cli():
    payload = {"start_date": "2026-11-30", "tier": "racer", "goal_type": "target", "goal_seconds": 5400,
               "race_date": "2027-03-13", "days_per_week": 4, "benchmarks": {"one_km_s": 240, "stations_s": {"8": 300}},
               "constraints": {"avoid_body_areas": ["wrists"]}}
    req = parse_request(payload)
    assert req.benchmarks.stations_s == {8: 300}
    out = subprocess.run([sys.executable, "-m", "hyrox_engine", "generate"], input=json.dumps(payload),
                         capture_output=True, text=True, check=True, cwd=Path(__file__).parents[1])
    plan = json.loads(out.stdout)
    assert plan["generator"] == "template" and len(plan["weeks"]) == 15
    assert plan["targets"]["goal_seconds"] == 5400
    s = plan["weeks"][0]["sessions"][0]
    assert {"scheduled_on", "type", "kind", "load", "blocks"} <= set(s)


def test_catalog_matches_sql_seed():
    seeded: set[str] = set()
    for path in sorted((Path(__file__).parents[2] / "supabase/migrations").glob("*.sql")):
        sql = path.read_text()
        for part in sql.split("insert into plans.exercises")[1:]:
            seed = part[:part.index(";")]
            seeded |= set(re.findall(r"\('([a-z_]+)',\s+'", seed))
    assert seeded == set(CATALOG)


# --- Coaching: weak stations drive the exercise mix ------------------------

def _slow_row_request(**kw):
    from hyrox_engine.targets import PastSplits
    # Row (station 5) far slower than the rest.
    splits = PastSplits(tuple([330] * 8), (250, 170, 220, 260, 480, 110, 260, 330), 360)
    return PlanRequest(start_date=date(2026, 12, 1), tier="racer", goal_type="target", goal_seconds=5400,
                       race_date=date(2027, 3, 20), days_per_week=5, past_splits=splits, **kw)


def test_weakest_station_comes_first_and_gets_station_and_accessory_work():
    from hyrox_engine.coaching import rank_stations
    req = _slow_row_request()
    plan = generate_plan(req)
    assert rank_stations(plan.targets, req.past_splits.stations, None).order[0] == 5
    strength = [s for w in plan.weeks[:3] for s in w.sessions if s.type == "strength"]
    notes = " ".join(b.notes or "" for s in strength for b in s.blocks)
    assert "For your row" in notes
    assert any("row" in s.rationale for s in strength)
    race_specific = [s for w in plan.weeks for s in w.sessions if s.type == "compromised_run"]
    assert race_specific and all(any(b.exercise_id in ("row", "skierg", "bike") for b in s.blocks) for s in race_specific)


def test_strength_days_rotate_lifts_and_always_finish_with_core_and_grip():
    plan = generate_plan(_slow_row_request())
    week1 = [s for s in plan.weeks[0].sessions if s.type == "strength"]
    assert len(week1) == 2
    assert week1[0].blocks[1].exercise_id != week1[1].blocks[1].exercise_id  # squat day and hinge day
    week4 = [s for s in plan.weeks[3].sessions if s.type == "strength"]
    if week4:
        assert week4[0].blocks[1].exercise_id != week1[0].blocks[1].exercise_id  # new 3-week block
    core = {"dead_bug", "pallof_press", "copenhagen_plank", "hanging_knee_raise", "plank"}
    grip = {"farmer_hold", "plate_pinch", "suitcase_hold"}
    for w in plan.weeks:
        for s in w.sessions:
            if s.type == "strength":
                ids = {b.exercise_id for b in s.blocks}
                assert ids & core and ids & grip


def test_strength_days_warm_up_cool_down_and_say_how_heavy():
    plan = generate_plan(_slow_row_request())
    strength = [s for w in plan.weeks for s in w.sessions if s.type == "strength"]
    assert strength
    for s in strength:
        assert s.blocks[0].label == "Dynamic warm-up" and s.blocks[-1].label == "Cool-down stretch"
        for b in s.blocks:
            assert "in reserve" not in (b.notes or "")
            if b.exercise_id in WEIGHTED | HELD:
                assert b.load_kg or "weight" in b.notes, b.label


def test_without_splits_first_timer_defaults_are_used():
    req = PlanRequest(start_date=date(2026, 12, 1), tier="finisher", days_per_week=4)
    plan = generate_plan(req)
    strength = [s for w in plan.weeks for s in w.sessions if s.type == "strength"]
    assert strength and "first-timers" in strength[0].rationale


def test_coached_plans_still_respect_injuries():
    from hyrox_engine.skeleton import Constraints
    plan = generate_plan(_slow_row_request(constraints=Constraints(avoid_body_areas=frozenset({"knees"}))))
    from hyrox_engine.exercises import CATALOG
    for w in plan.weeks:
        for s in w.sessions:
            for b in s.blocks:
                assert b.exercise_id == "run" or not (b.exercise_id and "knees" in CATALOG[b.exercise_id].body_areas)


# --- Race-date sweep (bug: taper_not_lighter on ~1 in 5 race dates) ---------

@pytest.mark.parametrize("tier", ["finisher", "racer"])
def test_every_race_date_builds_a_valid_plan(tier):
    for days_out in range(14, 7 * 30):
        req = racer(tier=tier, race_date=START + timedelta(days=days_out))
        plan = generate_plan(req)
        assert validate(req, plan.weeks) == [], days_out
        sk = build_skeleton(req)
        if sk.taper_weeks:
            assert sk.taper_weeks[0] - 1 not in sk.deload_weeks, days_out


def test_template_validation_failure_is_permanent_for_the_worker():
    from hyrox_engine.generator import PlanValidationError
    assert issubclass(PlanValidationError, ValueError)


# --- Warm-up days before the first Monday ------------------------------------

def test_saturday_start_gets_warmup_days_before_week_one():
    sat = date(2026, 11, 28)
    plan = generate_plan(racer(start_date=sat))
    assert plan.skeleton.start_date == START  # week 1 still starts Monday
    assert [s.scheduled_on for s in plan.warmup] == [sat, sat + timedelta(days=1)]
    assert all(s.type == "recovery" and s.target_rpe <= 2 and s.target_minutes <= 25 for s in plan.warmup)
    assert "stretch" in plan.warmup[-1].title.lower()  # Sunday: stretching only
    assert all(b.exercise_id == "mobility" for b in plan.warmup[-1].blocks)
    assert validate(racer(start_date=sat), plan.weeks) == []  # weeks unchanged by the warm-up
    d = plan.to_dict()
    assert d["start_date"] == sat.isoformat()
    week1 = d["weeks"][0]
    assert week1["start_date"] == START.isoformat()
    assert [s["scheduled_on"] for s in week1["sessions"][:2]] == [sat.isoformat(), (sat + timedelta(days=1)).isoformat()]


def test_monday_start_has_no_warmup():
    plan = generate_plan(racer())
    assert plan.warmup == []
    assert plan.to_dict()["start_date"] == START.isoformat()


def test_tuesday_start_mixes_easy_moves_stretching_and_rest():
    tue = date(2026, 11, 24)
    plan = generate_plan(racer(start_date=tue, race_date=RACE - timedelta(days=0)))
    days = [s.scheduled_on for s in plan.warmup]
    assert days[0] == tue and days[-1] == date(2026, 11, 29)
    assert len(days) < 6, "at least one warm-up day is a rest day"
    assert any(b.exercise_id == "run" for s in plan.warmup for b in s.blocks)


# --- A new 5 km time after the plan is built (Progress > Enter 5 km Time) ---

def test_reprice_finisher_without_benchmarks_gets_prediction_and_targets():
    from hyrox_engine.prediction import reprice
    req = {"start_date": "2026-11-30", "tier": "finisher", "goal_type": "finish", "benchmarks": {}}
    new_req, targets, prediction = reprice(req, 28 * 60)
    assert new_req["benchmarks"]["five_km_s"] == 1680
    assert req["benchmarks"] == {}  # the input is not changed
    assert targets is not None and prediction is not None
    assert len(prediction.station_seconds) == 8
    assert prediction.station_gap_seconds is not None


def test_reprice_keeps_stored_targets():
    from hyrox_engine.prediction import reprice
    stored = {"run_seconds": [300] * 8, "station_seconds": [240] * 8, "roxzone_seconds": 360,
              "split_source": "tier_default"}
    req = {"start_date": "2026-11-30", "tier": "racer", "goal_type": "target", "goal_seconds": 4680}
    _, targets, prediction = reprice(req, 25 * 60, stored)
    assert targets.station_seconds == tuple([240] * 8)
    assert prediction.gap_seconds == prediction.total_seconds - (2400 + 1920 + 360)


def test_reprice_refuses_silly_times():
    import pytest
    from hyrox_engine.prediction import reprice
    with pytest.raises(ValueError):
        reprice({"tier": "racer"}, 120)
