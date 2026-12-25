from datetime import date, timedelta

import pytest

from hyrox_engine.feedback import (DEFAULT_FEEDBACK, DayMetrics, FeedbackConfig, LogRow, PlanContext,
                                   PlannedRow, compute_state, evaluate, next_monday, recovery)
from hyrox_engine.program import RebuildError, rebuild_from
from hyrox_engine.skeleton import PlanRequest
from hyrox_engine.prediction import Benchmarks

TODAY = date(2027, 1, 10)  # a Sunday


def d(n: int) -> date:
    return TODAY + timedelta(days=n)


def run(day, minutes=45, rpe=4, target=4, hr=150, dist=8000, status="completed", pain=False, sid=None):
    return LogRow(day, status, minutes, rpe, hr, dist, pain, sid, "easy_run", target, "run")


def planned(day, typ="easy_run", minutes=45, rpe=4, done=False, taper=False, i=None):
    return PlannedRow(i or f"s{day.isoformat()}{typ}", day, typ, minutes, rpe, False, taper, done)


def ctx(upcoming=(), history=(), days=4, can=True, taper=None, tier="racer"):
    return PlanContext(tier, 0.10 if tier == "racer" else 0.05, days, can, taper, tuple(upcoming), tuple(history))


def week_ahead():
    return [planned(d(1), "intervals", 50, 8), planned(d(2), "strength", 55, 7),
            planned(d(4), "compromised_run", 55, 7), planned(d(6), "long_run", 75, 4),
            planned(d(8), "intervals", 50, 8), planned(d(13), "long_run", 75, 4)]


# --- State ------------------------------------------------------------------

def test_loads_and_ratio():
    logs = [run(d(-i), 60, 5) for i in range(0, 28, 2)]  # every other day, 300 load each
    s = compute_state(TODAY, logs, [], [])
    assert s.acute_load == 4 * 300  # days 0, -2, -4, -6
    assert s.chronic_load == round(14 * 300 / 4)
    assert s.load_ratio == pytest.approx(1200 / 1050, abs=0.01)


def test_log_without_rpe_uses_target():
    s = compute_state(TODAY, [run(TODAY, 40, None, target=6)], [], [])
    assert s.acute_load == 240


def nights(count, until=-1, hr=50, hrv=60, sleep=450):
    """Steady mornings, the last one `until` days from today."""
    return [DayMetrics(d(until - i), hr + i % 2, hrv + i % 3, sleep) for i in range(count)]


def test_a_new_athlete_has_no_load_ratio():
    # One week of training is not a "big jump" over an empty month.
    assert compute_state(TODAY, [run(d(-i), 60, 5) for i in range(7)], [], []).load_ratio is None


def test_one_sign_off_is_not_a_low_day():
    for m in (DayMetrics(TODAY, 50, 40, 450), DayMetrics(TODAY, 60, 60, 450), DayMetrics(TODAY, 50, 60, 300)):
        s = compute_state(TODAY, [], [], nights(30) + [m])
        assert s.readiness == "green" and len(s.signs_off) == 1


def test_two_signs_off_is_amber_and_two_days_running_is_red():
    amber = compute_state(TODAY, [], [], nights(30) + [DayMetrics(TODAY, 60, 40, 450)])
    assert amber.readiness == "amber" and amber.signs_off == ("hrv", "resting_hr")
    assert amber.hrv_vs_baseline_pct == pytest.approx(-34.4, abs=0.2)
    red = compute_state(TODAY, [], [], nights(30, until=-2)
                        + [DayMetrics(d(-1), 58, 60, 300), DayMetrics(TODAY, 60, 40, 450)])
    assert red.readiness == "red" and red.low_recovery_days_14d == 2


def test_the_range_is_the_athletes_own():
    # Hours and beats that swing a lot make a wide range; steady ones a narrow one.
    swings = [DayMetrics(d(-i), 50 + 8 * (i % 2), 40 + 40 * (i % 2), 480) for i in range(1, 31)]
    assert recovery(DayMetrics(TODAY, 57, 45, 480), swings).off == ()
    assert recovery(DayMetrics(TODAY, 57, 45, 480), nights(30)).off == ("hrv", "resting_hr")


def test_a_slow_drift_in_hrv_shows_in_the_week():
    # No single night is outside the range, but the week as a whole is low.
    old = [DayMetrics(d(-i), 50, 60 + 10 * (i % 3 - 1), 450) for i in range(7, 60)]
    week = [DayMetrics(d(-i), 50, 53, 450) for i in range(1, 7)]
    assert recovery(DayMetrics(TODAY, 50, 53, 450), old + week).off == ("hrv",)
    assert recovery(DayMetrics(TODAY, 50, 53, 450), old).off == ()


def test_still_learning_before_fourteen_nights():
    s = compute_state(TODAY, [], [], nights(13) + [DayMetrics(TODAY, 70, 20, 300)])
    assert s.readiness is None and s.hrv_vs_baseline_pct is None
    assert compute_state(TODAY, [], [], nights(14) + [DayMetrics(TODAY, 70, 20, 300)]).readiness == "amber"


def test_old_nights_leave_the_range():
    old = nights(20, until=-61, hr=70)
    assert recovery(DayMetrics(TODAY, 60, None, None), old).judged == ()


def test_no_metrics_no_readiness():
    s = compute_state(TODAY, [], [], [])
    assert s.readiness is None and s.low_recovery_days_14d == 0


def test_adherence_counts_past_non_rest_sessions():
    plan = [planned(d(-i), done=i % 2 == 0) for i in range(1, 15)] + [planned(d(-3), "rest", 0, None)]
    s = compute_state(TODAY, [], plan, [])
    assert s.adherence_2w == 0.5 and s.planned_2w == 14


def test_endurance_trend_from_speed_per_heartbeat():
    prior = [run(d(-20), 50, hr=150, dist=10000), run(d(-17), 50, hr=150, dist=10000)]
    faster = [run(d(-5), 50, hr=145, dist=10500), run(d(-2), 50, hr=145, dist=10500)]
    s = compute_state(TODAY, prior + faster, [], [])
    assert s.endurance_trend == "building" and s.endurance_change_pct > 3
    flat = [run(d(-5), 50, hr=150, dist=10000), run(d(-2), 50, hr=150, dist=10000)]
    assert compute_state(TODAY, prior + flat, [], []).endurance_trend == "stalling"
    assert compute_state(TODAY, flat, [], []).endurance_trend is None  # not enough history


# --- Rules ------------------------------------------------------------------

def state(**kw):
    base = compute_state(TODAY, [], [], [])
    from dataclasses import replace
    return replace(base, **kw)


def test_pain_flag_swaps_high_impact_sessions_for_a_week():
    out = evaluate(state(pain_flag_recent=True, pain_flags_14d=1), "log", ctx(week_ahead()))
    assert [o.rule_id for o in out] == ["S1"]
    s1 = out[0]
    assert s1.change["op"] == "swap"
    # Strength (not high impact) stays; runs in the next 7 days swap.
    assert len(s1.change["session_ids"]) == 3 and s1.scope == "week"


def test_red_readiness_swaps_todays_hard_session():
    up = [planned(TODAY, "intervals", 50, 8)] + week_ahead()
    out = evaluate(state(readiness="red", hrv_vs_baseline_pct=-22.0, signs_off=("hrv", "sleep"),
                         sleep_minutes_today=310), "daily", ctx(up))
    assert out[0].rule_id == "W1" and out[0].change["session_ids"] == [up[0].id]
    assert "(heart rate variability 22% below your usual, 5 hours 10 minutes of sleep)" in out[0].reason
    # Easy day: nothing to swap.
    assert evaluate(state(readiness="red"), "daily", ctx([planned(TODAY, "easy_run")])) == []


def test_weekly_only_rules_wait_for_the_weekly_review():
    s = state(rpe_delta_wk1=2.0, rpe_delta_wk2=1.8)
    assert evaluate(s, "daily", ctx(week_ahead())) == []
    out = evaluate(s, "weekly", ctx(week_ahead()))
    assert out[0].rule_id == "S2" and out[0].change == {
        "op": "scale", "factor": 0.6, "session_ids": [r.id for r in week_ahead()[:4]]}


def test_a_big_jump_in_load_rebuilds_the_program_lighter():
    out = evaluate(state(load_ratio=1.5), "weekly", ctx(week_ahead()))
    assert [o.rule_id for o in out] == ["PC-risk"]
    pc = out[0]
    assert pc.scope == "program" and pc.change["op"] == "regenerate"
    assert pc.change["volume_factor"] == 0.85 and pc.change["from_date"] == next_monday(TODAY).isoformat()
    assert pc.reason.startswith("This week's training is 1.5 times your 4-week average")
    assert "injury" not in (pc.title + pc.reason).lower()  # a load ratio doesn't predict one


def test_program_changes_need_a_stored_request_and_stay_out_of_the_taper():
    s = state(load_ratio=1.5)
    assert evaluate(s, "weekly", ctx(week_ahead(), can=False)) == []
    assert evaluate(s, "weekly", ctx(week_ahead(), taper=d(1))) == []


def test_low_adherence_drops_a_day():
    out = evaluate(state(adherence_2w=0.5, planned_2w=8), "weekly", ctx(week_ahead(), days=4))
    assert out[0].rule_id == "A1" and out[0].change["days_per_week"] == 3
    assert evaluate(state(adherence_2w=0.5, planned_2w=8), "weekly", ctx(week_ahead(), days=3)) == []


def test_skipping_the_same_session_three_times_offers_a_shorter_one():
    history = [planned(d(-14), "intervals"), planned(d(-7), "intervals"), planned(d(-3), "intervals")]
    out = evaluate(state(), "log", ctx(week_ahead(), history))
    assert out[0].rule_id == "A2" and out[0].change == {"op": "scale", "factor": 0.7,
                                                         "session_ids": [week_ahead()[0].id]}
    history[1] = planned(d(-7), "intervals", done=True)
    assert evaluate(state(), "log", ctx(week_ahead(), history)) == []


def test_endurance_building_rebuilds_bigger_instead_of_p1():
    s = state(endurance_trend="building", endurance_change_pct=4.2, rpe_delta_wk1=-1.6,
              rpe_delta_wk2=-1.5, adherence_2w=1.0, adherence_4w=0.95)
    out = evaluate(s, "weekly", ctx(week_ahead()))
    assert [o.rule_id for o in out] == ["PC-build"]
    assert out[0].change["volume_factor"] == 1.1
    # Without the endurance gain it is a one-week P1 raise.
    out = evaluate(state(rpe_delta_wk1=-1.6, rpe_delta_wk2=-1.5, adherence_2w=1.0), "weekly", ctx(week_ahead()))
    assert [o.rule_id for o in out] == ["P1"] and out[0].change["factor"] == 1.1


def test_stalling_endurance_adds_a_day():
    s = state(endurance_trend="stalling", endurance_change_pct=0.2, adherence_4w=0.9)
    out = evaluate(s, "weekly", ctx(week_ahead(), days=4))
    assert out[0].rule_id == "PC-stall" and out[0].change["days_per_week"] == 5
    out = evaluate(s, "weekly", ctx(week_ahead(), days=6))
    assert out[0].change["volume_factor"] == 1.05


def test_over_plan_load_trims_next_week():
    out = evaluate(state(acute_load=3000, planned_load_7d=2000), "weekly", ctx(week_ahead()))
    assert out[0].rule_id == "W2" and out[0].change["factor"] == 0.8


def test_order_cap_and_open_rules():
    s = state(pain_flag_recent=True, load_ratio=1.5, adherence_2w=0.5, planned_2w=8,
              acute_load=3000, planned_load_7d=2000)
    out = evaluate(s, "weekly", ctx(week_ahead()))
    # S1 is exempt from the cap; then 2 more in Safety, Adherence, Progress order.
    assert [o.rule_id for o in out] == ["S1", "PC-risk", "A1"]
    out = evaluate(s, "weekly", ctx(week_ahead()), open_rules={"S1", "PC-risk"}, created_last_7d=1)
    assert [o.rule_id for o in out] == ["A1"]


def test_config_from_thresholds_ignores_unknown_keys():
    cfg = FeedbackConfig.from_thresholds({"risk_load_ratio": 1.5, "nope": 1}, "coach-v1")
    assert cfg.risk_load_ratio == 1.5 and cfg.version == "coach-v1"
    assert evaluate(state(load_ratio=1.4), "weekly", ctx(week_ahead()), cfg=cfg) == []


# --- Program rebuild ---------------------------------------------------------

REQ = PlanRequest(start_date=date(2026, 11, 30), tier="racer", goal_type="target", goal_seconds=5400,
                  race_date=date(2027, 3, 13), days_per_week=4, benchmarks=Benchmarks(one_km_s=240))


def load(weeks):
    return {w.number: w.planned_load for w in weeks}


def test_rebuild_keeps_week_numbers_and_starts_on_the_monday():
    base = load(rebuild_from(REQ, date(2027, 1, 11)))
    lighter = rebuild_from(REQ, date(2027, 1, 11), volume_factor=0.85)
    assert lighter[0].start_date == date(2027, 1, 11) and lighter[0].number == 7
    # Lighter overall; the cap trim on the original week can leave one week level.
    assert sum(load(lighter).values()) < 0.95 * sum(base.values())
    assert all(l <= base[w] * 1.02 for w, l in load(lighter).items())


def test_rebuild_bigger_phases_in_and_respects_the_cap():
    base = load(rebuild_from(REQ, date(2027, 1, 11)))
    bigger = load(rebuild_from(REQ, date(2027, 1, 11), volume_factor=1.1))
    assert sum(bigger.values()) > sum(base.values())


def test_rebuild_with_fewer_days():
    weeks = rebuild_from(REQ, date(2027, 1, 11), days_per_week=3)
    assert all(len([s for s in w.sessions if s.type != "rest"]) <= 3 for w in weeks)


def test_rebuild_past_the_race_fails():
    with pytest.raises(RebuildError):
        rebuild_from(REQ, date(2027, 4, 5))


# --- Recovery adapts intensity (sleep, amber, W3) ----------------------------

def test_short_sleep_is_off_from_the_first_night():
    assert recovery(DayMetrics(TODAY, sleep_minutes=330), []).off == ("sleep",)
    assert recovery(DayMetrics(TODAY, sleep_minutes=370), []).off == ()
    # Six and a half hours is short for someone who sleeps eight and a half.
    assert recovery(DayMetrics(TODAY, sleep_minutes=390), nights(20, sleep=510)).off == ("sleep",)
    # Sleep alone can't make a low day: it takes two signs.
    assert compute_state(TODAY, [], [], [DayMetrics(TODAY, sleep_minutes=330)]).readiness is None


def test_amber_readiness_eases_todays_hard_session():
    up = [planned(TODAY, "intervals", 50, 8)] + week_ahead()
    out = evaluate(state(readiness="amber", hrv_vs_baseline_pct=-18.0, sleep_minutes_today=310,
                         signs_off=("hrv", "sleep")), "daily", ctx(up))
    [w3] = out
    assert w3.rule_id == "W3" and w3.group == "safety" and w3.scope == "today"
    assert w3.change == {"op": "scale", "factor": 0.8, "rpe_cap": 6, "session_ids": [up[0].id]}
    assert "heart rate variability 18% below your usual, 5 hours 10 minutes of sleep" in w3.reason
    assert "effort 6 out of 10" in w3.reason and "RPE" not in w3.reason
    # An easy day needs no change.
    assert evaluate(state(readiness="amber"), "daily", ctx([planned(TODAY, "easy_run", 40, 4)])) == []


def test_todays_readiness_rules_skip_the_weekly_cap():
    up = [planned(TODAY, "intervals", 50, 8)]
    assert [o.rule_id for o in evaluate(state(readiness="amber"), "daily", ctx(up), created_last_7d=5)] == ["W3"]
    assert [o.rule_id for o in evaluate(state(readiness="red"), "daily", ctx(up), created_last_7d=5)] == ["W1"]
