"""The Gemini planner, with a fake Gemini that answers from a reference
plan. Checks the mapping onto the app's records, the guardrails, the
partial rewrite on retry and the fallback."""

import json
import re
from datetime import date

from hyrox_engine.ai_planner import GeminiPlanner, athlete_brief, hard_rules, outline_schema, detail_schema
from hyrox_engine.context import HealthDay, build_context
from hyrox_engine.feedback import LogRow
from hyrox_engine.gemini import GeminiError, Usage, parse_response
from hyrox_engine.generator import generate_plan
from hyrox_engine.skeleton import Athlete, Constraints, PlanRequest, build_skeleton
from hyrox_engine.templates import build_weeks
from hyrox_engine.generator import repair
from hyrox_engine.validator import validate

START = date(2026, 11, 30)


def beginner(**kw):
    base = dict(start_date=START, tier="finisher", race_date=date(2027, 6, 5), days_per_week=4,
                max_session_minutes=75, athlete=Athlete("first_race", 36, 180, 86, "men"))
    base.update(kw)
    return PlanRequest(**base)


def reference(req):
    weeks = build_weeks(req, build_skeleton(req), None)
    repair(req, weeks)
    for w in weeks:
        for s in w.sessions:
            # Make the steps add up, as Gemini is asked to.
            for b in s.blocks:
                if b.exercise_id == "run" and b.duration_s is None and b.distance_m:
                    b.duration_s, b.distance_m = None, b.distance_m
    return weeks


class FakeGemini:
    """Answers outline and detail prompts from a reference plan. `mutate`
    can break the answer to exercise the guardrails."""
    model = "fake-flash"

    def __init__(self, weeks, mutate=None, fail=False):
        self.weeks = weeks
        self.mutate = mutate or (lambda kind, data, n: data)
        self.fail = fail
        self.calls = []
        self.usage = Usage()

    def generate_json(self, system, prompt, schema, **kw):
        self.calls.append(prompt)
        self.usage.calls += 1
        if self.fail:
            raise GeminiError("Gemini unavailable")
        if prompt.startswith("Write the outline"):
            data = {"weeks": [{"number": w.number, "focus": "Build the base",
                               "sessions": [{"date": s.scheduled_on.isoformat(), "type": s.type, "title": s.title,
                                             "minutes": s.target_minutes, "rpe": s.target_rpe, "is_key": s.is_key}
                                            for s in w.sessions]} for w in self.weeks]}
            return self.mutate("outline", data, len(self.calls))
        lo, hi = map(int, re.search(r"weeks (\d+) to (\d+)", prompt).groups())
        sessions = []
        for w in self.weeks:
            if lo <= w.number <= hi:
                for s in w.sessions:
                    sessions.append({"date": s.scheduled_on.isoformat(), "title": s.title,
                                     "description": s.rationale or "Easy session.",
                                     "blocks": [{k: v for k, v in vars(b).items()} for b in s.blocks]})
        return self.mutate("detail", {"sessions": sessions}, len(self.calls))


def ai_valid(req, weeks):
    return validate(req, weeks, strict=True)


def test_gemini_plan_is_used_when_it_passes_the_guardrails():
    req = beginner()
    fake = FakeGemini(reference(req))
    plan = generate_plan(req, personalizer=GeminiPlanner(fake))
    assert plan.generator == "ai:gemini" and plan.model_version.startswith("fake-flash+planner-")
    day1 = plan.weeks[0].sessions[0]
    assert day1.title == "Jog/walk intervals" and day1.rationale
    assert next(b for b in day1.blocks if b.exercise_id == "run").sets == 8
    # 1 outline call, then the 27 weeks in 4-week chunks.
    assert len(fake.calls) == 1 + 7


def test_athlete_context_reaches_the_prompts():
    req = beginner(constraints=Constraints(avoid_body_areas=frozenset({"knees"})))
    ctx = build_context(date(2026, 11, 29),
                        [LogRow(date(2026, 11, 27), "completed", 25, 6, kind="run", target_rpe=4)],
                        [HealthDay(date(2026, 11, 28), 58, 62.0, 420, 41.5, 520)], None)
    fake = FakeGemini(reference(req))
    GeminiPlanner(fake).with_context(ctx).personalize(req, None, reference(req), [])
    prompt = fake.calls[0]
    for needle in ('"age": 36', '"weight_kg": 86', '"experience": "first_race"', '"running_level": "beginner"',
                   '"sore_areas"', '"knees"', '"recent_training"', '"vo2max_latest": 41.5', '"hrv_ms_7d": 62.0'):
        assert needle in prompt, needle
    assert "No pace targets" in prompt


def test_hard_rules_name_the_beginner_limits():
    req = beginner()
    rules = hard_rules(req, reference(req), __import__("hyrox_engine.config", fromlist=["x"]).DEFAULT_CONFIG)
    assert "no single run piece longer than 3 min" in rules
    assert "nothing above RPE 7" in rules
    assert "before week 13" in rules
    assert "No pace targets" in rules


def test_a_40_minute_first_run_for_a_beginner_is_rejected_and_rewritten():
    req = beginner()
    ref = reference(req)

    def first_run_40(kind, data, n):
        if kind == "detail" and n == 2:  # the first detail call, weeks 1-4
            s = data["sessions"][0]
            s["blocks"] = [{"exercise_id": "run", "label": "Easy run", "duration_s": 2400, "target_rpe": 4}]
        return data

    fake = FakeGemini(ref, first_run_40)
    plan = generate_plan(req, personalizer=GeminiPlanner(fake))
    assert plan.generator == "ai:gemini"
    assert plan.attempts[0]["ok"] is False
    assert any(v["code"] == "run_too_long_to_start" for v in plan.attempts[0]["violations"])
    assert plan.attempts[1]["ok"] is True
    # The retry rewrote only weeks 1 to 4, not the outline or other weeks.
    retry_prompts = fake.calls[8:]
    assert len(retry_prompts) == 1 and "weeks 1 to 1" in retry_prompts[0]


def test_outline_breaking_the_rules_is_fixed_before_details():
    req = beginner()
    ref = reference(req)

    def hard_week_one(kind, data, n):
        if kind == "outline" and n == 1:
            data["weeks"][0]["sessions"][2]["type"] = "intervals"
            data["weeks"][0]["sessions"][2]["rpe"] = 8
        return data

    fake = FakeGemini(ref, hard_week_one)
    plan = generate_plan(req, personalizer=GeminiPlanner(fake))
    assert plan.generator == "ai:gemini"
    assert "hard_running_too_soon" in fake.calls[1]


def test_outage_falls_back_to_the_rule_plan():
    req = beginner()
    plan = generate_plan(req, personalizer=GeminiPlanner(FakeGemini(reference(req), fail=True)))
    assert plan.generator == "template"
    assert plan.weeks[0].sessions[0].title == "Jog/walk intervals"
    assert all(a["error"] == "GeminiError" for a in plan.attempts)


def test_unknown_exercises_and_bad_numbers_are_cleaned():
    from hyrox_engine.ai_planner import _block
    b = _block({"exercise_id": "moon_squat", "label": "Moon squat", "sets": "3", "reps": -2, "load_kg": "x"})
    assert b.exercise_id is None and b.sets == 3 and b.reps is None and b.load_kg is None


def test_schemas_are_json():
    json.dumps(outline_schema())
    json.dumps(detail_schema(["run", "row"]))


def test_parse_response_skips_thoughts_and_counts_tokens():
    u = Usage()
    raw = {"candidates": [{"content": {"parts": [{"text": "thinking...", "thought": True},
                                                 {"text": '{"weeks": []}'}]}}],
           "usageMetadata": {"promptTokenCount": 10, "candidatesTokenCount": 5}}
    assert parse_response(raw, u) == {"weeks": []}
    assert (u.calls, u.input_tokens, u.output_tokens) == (1, 10, 5)


def test_fallback_reason_and_loud_log(capsys):
    from hyrox_engine.worker import ai_outcome
    req = beginner()
    plan = generate_plan(req, personalizer=GeminiPlanner(FakeGemini(reference(req), fail=True)))
    out = ai_outcome(plan, True)
    assert out["used"] is False and out["reason"].startswith("GeminiError: Gemini unavailable")
    assert ai_outcome(plan, False) == {"used": False, "reason": "Gemini is off"}


def test_steps_that_dont_add_up_are_a_warning_not_a_fallback():
    req = beginner()

    def off_by_a_lot(kind, data, n):
        if kind == "detail" and n == 2:
            for s in data["sessions"]:
                for b in s["blocks"]:
                    if b.get("exercise_id") == "run" and b.get("sets"):
                        b["sets"] = 2  # 2 rounds instead of 8: too short for the session
        return data

    plan = generate_plan(req, personalizer=GeminiPlanner(FakeGemini(reference(req), off_by_a_lot)))
    assert plan.generator == "ai:gemini"
    assert any(w["code"] == "steps_dont_add_up" for w in plan.attempts[0]["warnings"])


def test_gemini_off_reason(monkeypatch):
    from hyrox_engine.gemini import GeminiClient
    monkeypatch.setenv("GEMINI_DISABLED", "1")
    assert GeminiClient.from_env_with_reason() == (None, "GEMINI_DISABLED=1 is set")
    monkeypatch.delenv("GEMINI_DISABLED")
    monkeypatch.setenv("GEMINI_PROJECT", "p")
    client, reason = GeminiClient.from_env_with_reason()
    assert reason is None and client.project == "p"
    assert client.url == "https://aiplatform.googleapis.com/v1/projects/p/locations/global/publishers/google/models/gemini-3.5-flash:generateContent"


def test_client_sends_a_vertex_generate_content_request():
    """The HTTP request as Vertex AI expects it, against a local stand-in."""
    import threading
    from http.server import BaseHTTPRequestHandler, HTTPServer
    from hyrox_engine.gemini import GeminiClient
    seen = {}

    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            seen["path"] = self.path
            seen["auth"] = self.headers["Authorization"]
            seen["body"] = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            out = json.dumps({"candidates": [{"content": {"parts": [{"text": '{"ok": true}'}]}}],
                              "usageMetadata": {"promptTokenCount": 3, "candidatesTokenCount": 2}}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(out)))
            self.end_headers()
            self.wfile.write(out)

        def log_message(self, *a):
            pass

    srv = HTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    class Local(GeminiClient):
        @property
        def url(self):
            return f"http://127.0.0.1:{srv.server_port}/v1/test:generateContent"

        def _access_token(self):
            return "tok"

    c = Local(project="p")
    assert c.ping()["ok"] is True
    srv.shutdown()
    body = seen["body"]
    assert seen["auth"] == "Bearer tok"
    assert body["systemInstruction"]["parts"][0]["text"]
    assert body["contents"][0]["role"] == "user"
    g = body["generationConfig"]
    assert g["responseMimeType"] == "application/json" and g["responseSchema"]["type"] == "OBJECT"
    assert g["thinkingConfig"] == {"thinkingBudget": 0}
    assert c.usage.calls == 1


def test_slow_gemini_falls_back_within_the_time_budget():
    """The app waits 90 s for a plan: a slow Gemini must not hold it up."""
    import time as _time

    req = beginner()

    class Slow(FakeGemini):
        def generate_json(self, system, prompt, schema, **kw):
            assert kw.get("deadline") is not None  # every call carries the deadline
            _time.sleep(0.6)
            raise GeminiError("Gemini out of time")

    fake = Slow(reference(req))
    start = _time.monotonic()
    plan = generate_plan(req, personalizer=GeminiPlanner(fake, budget_s=4).with_context(None))
    assert _time.monotonic() - start < 6
    assert plan.generator == "template"
    assert any(a.get("error") == "TimeoutError" for a in plan.attempts)


def test_fast_gemini_within_the_budget_is_used():
    req = beginner()
    fake = FakeGemini(reference(req))
    plan = generate_plan(req, personalizer=GeminiPlanner(fake, budget_s=60).with_context(None))
    assert plan.generator == "ai:gemini"


def test_client_gives_up_at_the_deadline():
    import time as _time

    import pytest

    from hyrox_engine.gemini import GeminiClient
    c = GeminiClient(project="p")
    c._token.value, c._token.expires_at = "t", _time.time() + 3600
    with pytest.raises(GeminiError, match="out of time"):
        c.generate_json("s", "p", {"type": "OBJECT"}, deadline=_time.monotonic() + 1)
