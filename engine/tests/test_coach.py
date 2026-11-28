"""The weekly AI coach review, with a fake Gemini."""

from dataclasses import replace

import pytest

from hyrox_engine.coach import to_drafts, weekly_review, build_prompt
from hyrox_engine.feedback import compute_state, evaluate
from hyrox_engine.gemini import GeminiError
from test_feedback import TODAY, ctx, d, planned, week_ahead


def state(**kw):
    return replace(compute_state(TODAY, [], [], []), **kw)


class Fake:
    def __init__(self, answer=None, fail=False):
        self.answer, self.fail, self.prompts, self.schemas = answer, fail, [], []

    def generate_json(self, system, prompt, schema, **kw):
        self.prompts.append(prompt)
        self.schemas.append(schema)
        if self.fail:
            raise GeminiError("down")
        return self.answer


BRIEF = {"about": {"age": 36}, "health": {"hrv_ms_7d": 52.0}}


def test_coach_scales_sessions_it_was_shown_and_explains_why():
    plan = ctx(week_ahead())
    ids = [r.id for r in plan.upcoming[:2]]
    fake = Fake({"summary": "Two hard weeks and low HRV.", "changes": [
        {"kind": "scale_sessions", "group": "safety", "title": "Shorter sessions this week",
         "reason": "Your HRV was down on 4 days, so trim the next two sessions.", "session_ids": ids,
         "factor": 0.8}]})
    review = weekly_review(fake, BRIEF, state(), plan, [], TODAY)
    assert review.source == "ai" and review.summary == "Two hard weeks and low HRV."
    [s] = review.drafts
    assert s.rule_id == "AI-1" and s.change == {"op": "scale", "factor": 0.8, "session_ids": ids}
    assert '"hrv_ms_7d": 52.0' in fake.prompts[0] and ids[0] in fake.prompts[0]
    assert fake.schemas[0]["properties"]["changes"]["items"]["properties"]["session_ids"]["items"]["enum"] == \
        [r.id for r in plan.upcoming]


def test_safety_rules_always_stay():
    plan = ctx(week_ahead())
    rules = evaluate(state(pain_flag_recent=True, pain_flags_14d=1), "weekly", plan)
    assert [r.rule_id for r in rules] == ["S1"]
    review = weekly_review(Fake({"summary": "", "changes": []}), BRIEF, state(), plan, rules, TODAY)
    assert [r.rule_id for r in review.drafts] == ["S1"]


def test_coach_can_keep_and_reword_a_rule():
    plan = ctx(week_ahead())
    rules = evaluate(state(rpe_delta_wk1=2.0, rpe_delta_wk2=2.0), "weekly", plan)
    assert rules[0].rule_id == "S2"
    review = weekly_review(Fake({"summary": "", "changes": [
        {"kind": "keep_rule", "rule_id": "S2", "group": "safety", "title": "Take a lighter week",
         "reason": "Sessions felt 2 points harder than planned for two weeks; a lighter week lets you absorb it."}]}),
        BRIEF, state(), plan, rules, TODAY)
    [s2] = review.drafts
    assert s2.rule_id == "S2" and s2.change == rules[0].change and "absorb" in s2.reason


@pytest.mark.parametrize("change", [
    {"kind": "scale_sessions", "session_ids": ["made-up"], "factor": 0.8},
    {"kind": "scale_sessions", "session_ids": ["s" + d(1).isoformat() + "intervals"], "factor": 1.5},
    {"kind": "rebuild_ahead", "volume_factor": 0.4},
    {"kind": "teleport"},
])
def test_changes_outside_the_limits_fall_back_to_the_rules(change):
    plan = ctx(week_ahead())
    answer = {"summary": "", "changes": [{"group": "progress", "title": "x", "reason": "y", **change}]}
    with pytest.raises(ValueError):
        to_drafts(answer, plan, [], TODAY)
    review = weekly_review(Fake(answer), BRIEF, state(), plan, [], TODAY)
    assert review.source == "rules"


def test_taper_sessions_are_off_limits():
    rows = [planned(d(1), taper=True)]
    with pytest.raises(ValueError):
        to_drafts({"changes": [{"kind": "swap_to_recovery", "group": "safety", "title": "x", "reason": "y",
                                "session_ids": [rows[0].id]}]}, ctx(rows), [], TODAY)


def test_rebuild_ahead_becomes_a_program_change_from_monday():
    plan = ctx(week_ahead())
    [s] = to_drafts({"changes": [{"kind": "rebuild_ahead", "group": "adherence", "title": "Train 3 days a week",
                                  "reason": "You've done half the sessions for 3 weeks.", "days_per_week": 3}]},
                    plan, [], TODAY)
    assert s.scope == "program" and s.change["op"] == "regenerate" and s.change["days_per_week"] == 3
    assert s.change["by"] == "ai" and s.change["from_date"] == d(1).isoformat()


def test_outage_uses_the_rules():
    plan = ctx(week_ahead())
    rules = evaluate(state(rpe_delta_wk1=2.0, rpe_delta_wk2=2.0), "weekly", plan)
    review = weekly_review(Fake(fail=True), BRIEF, state(), plan, rules, TODAY)
    assert review.source == "rules" and review.drafts == rules


def test_at_most_two_changes():
    plan = ctx(week_ahead())
    ids = [r.id for r in plan.upcoming]
    many = [{"kind": "scale_sessions", "group": "progress", "title": "t", "reason": "r",
             "session_ids": [i], "factor": 0.9} for i in ids]
    assert len(to_drafts({"changes": many}, plan, [], TODAY)) == 2


def test_coach_can_lower_intensity_with_an_rpe_cap():
    plan = ctx(week_ahead())
    ids = [plan.upcoming[0].id]
    fake = Fake({"summary": "Low HRV and short nights.", "changes": [
        {"kind": "scale_sessions", "group": "safety", "title": "Easier intervals",
         "reason": "You slept under 6 hours on 3 nights, so keep the intervals but cap them at RPE 6.",
         "session_ids": ids, "factor": 1.0, "rpe_cap": 6}]})
    [s] = weekly_review(fake, BRIEF, state(), plan, [], TODAY).drafts
    assert s.change == {"op": "scale", "factor": 1.0, "rpe_cap": 6, "session_ids": ids}
    assert "rpe_cap" in fake.schemas[0]["properties"]["changes"]["items"]["properties"]
    assert "lower intensity" in __import__("hyrox_engine.coach", fromlist=["SYSTEM"]).SYSTEM


@pytest.mark.parametrize("extra", [{"factor": 1.0}, {"factor": 0.9, "rpe_cap": 1}, {"factor": 1.05, "rpe_cap": 6}])
def test_rpe_cap_limits(extra):
    plan = ctx(week_ahead())
    answer = {"summary": "", "changes": [{"kind": "scale_sessions", "group": "safety", "title": "x", "reason": "y",
                                          "session_ids": [plan.upcoming[0].id], **extra}]}
    with pytest.raises(ValueError):
        to_drafts(answer, plan, [], TODAY)


def test_weekly_review_keeps_the_amber_ease_off():
    up = [planned(TODAY, "intervals", 50, 8)] + week_ahead()
    plan = ctx(up)
    rules = evaluate(state(readiness="amber"), "weekly", plan)
    assert "W3" in [r.rule_id for r in rules]
    review = weekly_review(Fake({"summary": "", "changes": []}), BRIEF, state(), plan, rules, TODAY)
    assert "W3" in [r.rule_id for r in review.drafts]
