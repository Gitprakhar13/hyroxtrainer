"""Worker tests against a real database with the migrations applied.
Skipped unless DATABASE_URL is set:

    scripts/with-test-db.sh bash -c "cd engine && python -m pytest -q tests/test_worker.py"
"""

import json
import os
import uuid

import pytest

psycopg = pytest.importorskip("psycopg")
URL = os.environ.get("DATABASE_URL")
pytestmark = pytest.mark.skipif(not URL, reason="needs DATABASE_URL with migrations applied")

from hyrox_engine.worker import run_once  # noqa: E402

REQUEST = {"start_date": "2026-11-30", "tier": "racer", "goal_type": "target", "goal_seconds": 5400,
           "race_date": "2027-03-13", "days_per_week": 4, "benchmarks": {"one_km_s": 240}}


@pytest.fixture
def conn():
    with psycopg.connect(URL, autocommit=True) as c:
        yield c


def make_user_and_goal(conn):
    uid, gid = uuid.uuid4(), uuid.uuid4()
    with conn.cursor() as cur:
        cur.execute("insert into auth.users (id, is_anonymous) values (%s, true)", (uid,))
        cur.execute("""insert into plans.goals (id, user_id, race_date, type, target_seconds)
                       values (%s, %s, '2027-03-13', 'target', 5400)""", (gid, uid))
    return uid, gid


def allow_ai(conn, uid):
    with conn.cursor() as cur:
        cur.execute("insert into health.consents (user_id, scope, policy_version) values (%s, 'ai_processing', 'v1')", (uid,))


def enqueue(conn, uid, payload):
    with conn.cursor() as cur:
        cur.execute("""insert into ops.jobs (kind, user_id, payload)
                       values ('plan.generate', %s, %s::jsonb) returning id""", (uid, json.dumps(payload)))
        return cur.fetchone()[0]


def job(conn, jid):
    with conn.cursor() as cur:
        cur.execute("select status, result, last_error, attempts from ops.jobs where id = %s", (jid,))
        return cur.fetchone()


def test_generates_and_stores_a_draft_plan(conn):
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "name": "Chicago", "request": REQUEST})
    assert run_once(conn, "test")
    status, result, err, _ = job(conn, jid)
    assert status == "succeeded", err
    pid = result["plan_id"]
    with conn.cursor() as cur:
        cur.execute("select status, name, generator, start_date::text from plans.plans where id = %s", (pid,))
        assert cur.fetchone() == ("draft", "Chicago", "template", "2026-11-30")
        cur.execute("select count(*) from plans.weeks where plan_id = %s", (pid,))
        assert cur.fetchone()[0] == 15
        cur.execute("""select count(*) from plans.blocks b join plans.sessions s on s.id = b.session_id
                       where s.plan_id = %s""", (pid,))
        assert cur.fetchone()[0] > 0
        cur.execute("select roxzone_seconds from plans.segment_targets where goal_id = %s", (gid,))
        assert cur.fetchone()[0] > 0
        cur.execute("select snapshot->>'generator' from plans.plan_versions where plan_id = %s and version = 1", (pid,))
        assert cur.fetchone()[0] == "template"
        cur.execute("select count(*) from ops.outbox where event_type = 'plan.generated' and aggregate_id = %s", (pid,))
        assert cur.fetchone()[0] == 1


def test_warmup_days_are_stored_with_week_one(conn):
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": {**REQUEST, "start_date": "2026-11-28"}})
    assert run_once(conn, "test")
    status, result, err, _ = job(conn, jid)
    assert status == "succeeded", err
    pid = result["plan_id"]
    with conn.cursor() as cur:
        cur.execute("select start_date::text from plans.plans where id = %s", (pid,))
        assert cur.fetchone()[0] == "2026-11-28"
        cur.execute("""select s.scheduled_on::text, w.number, w.start_date::text from plans.sessions s
                         join plans.weeks w on w.id = s.week_id
                        where s.plan_id = %s and s.scheduled_on < '2026-11-30' order by 1""", (pid,))
        assert cur.fetchall() == [("2026-11-28", 1, "2026-11-30"), ("2026-11-29", 1, "2026-11-30")]


def test_bad_request_is_dead_without_retry(conn):
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": {**REQUEST, "goal_seconds": 100}})
    assert run_once(conn, "test")
    status, _, err, attempts = job(conn, jid)
    assert status == "dead" and attempts == 1 and "ValueError" in err


def test_someone_elses_goal_is_refused(conn):
    uid, _ = make_user_and_goal(conn)
    _, other_goal = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(other_goal), "request": REQUEST})
    assert run_once(conn, "test")
    status, _, err, _ = job(conn, jid)
    assert status == "dead" and "goal not found" in err


def test_empty_queue(conn):
    while run_once(conn, "test"):
        pass
    assert not run_once(conn, "test")


def test_http_drain_needs_the_token(conn, monkeypatch):
    import threading
    import urllib.error
    import urllib.request

    from hyrox_engine import worker

    monkeypatch.setenv("WORKER_TOKEN", "secret-token")
    monkeypatch.setenv("PORT", "18733")
    threading.Thread(target=worker.serve, args=([],), daemon=True).start()
    base = "http://127.0.0.1:18733"
    for _ in range(50):
        try:
            urllib.request.urlopen(f"{base}/health", timeout=1)
            break
        except OSError:
            import time
            time.sleep(0.05)

    def post(token, query="?wait=1"):
        req = urllib.request.Request(f"{base}/drain{query}", method="POST", headers={"Authorization": f"Bearer {token}"})
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return r.status, json.loads(r.read())
        except urllib.error.HTTPError as e:
            return e.code, None

    assert post("wrong")[0] == 401
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": REQUEST})
    status, body = post("secret-token")
    assert status == 200 and body["processed"] >= 1
    assert job(conn, jid)[0] == "succeeded"

    # Without wait=1 the drain answers at once and works in the background.
    jid2 = enqueue(conn, uid, {"goal_id": str(gid), "request": REQUEST})
    status, body = post("secret-token", query="")
    assert status == 202 and body["started"] in (True, False)
    import time
    for _ in range(100):
        if job(conn, jid2)[0] == "succeeded":
            break
        time.sleep(0.1)
    assert job(conn, jid2)[0] == "succeeded"


def test_gemini_plan_gets_training_and_health_context(conn):
    """With the health sync consent the coach sees the daily summaries; the
    plan is stored as Gemini's, with its model and token use recorded."""
    import sys
    sys.path.insert(0, os.path.dirname(__file__))
    from datetime import date, timedelta
    from test_ai_planner import FakeGemini, reference
    from hyrox_engine.ai_planner import GeminiPlanner
    from hyrox_engine.requests import parse_request

    uid, gid = make_user_and_goal(conn)
    allow_ai(conn, uid)
    request = {**REQUEST, "tier": "finisher", "goal_type": "finish", "goal_seconds": None, "benchmarks": {},
               "athlete": {"experience": "first_race", "age": 36, "weight_kg": 86, "sex": "men"}}
    today = date.today()
    with conn.cursor() as cur:
        cur.execute("insert into health.consents (user_id, scope, policy_version) values (%s, 'health_sync', 'v1')", (uid,))
        cur.execute("""insert into metrics.daily_metrics (user_id, day, resting_hr, hrv_ms, sleep_minutes, vo2max)
                       values (%s, %s, 57, 64.5, 430, 39.5)""", (uid, today - timedelta(days=1)))
    fake = FakeGemini(reference(parse_request(request)))
    jid = enqueue(conn, uid, {"goal_id": str(gid), "name": "First Hyrox", "request": request})
    assert run_once(conn, "test", GeminiPlanner(fake))
    status, result, err, _ = job(conn, jid)
    assert status == "succeeded", err
    assert result["generator"] == "ai:gemini"
    assert '"vo2max_latest": 39.5' in fake.calls[0] and '"age": 36' in fake.calls[0]
    with conn.cursor() as cur:
        cur.execute("select model_version from plans.plans where id = %s", (result["plan_id"],))
        assert cur.fetchone()[0].startswith("fake-flash+planner-")
        cur.execute("""select snapshot->'attempts' from plans.plan_versions where plan_id = %s""", (result["plan_id"],))
        attempts = cur.fetchone()[0]
        assert attempts[-1]["usage"]["calls"] == len(fake.calls)
        cur.execute("""select count(*) from ops.audit_log where subject_user_id = %s and actor_type = 'ai'""", (uid,))
        assert cur.fetchone()[0] == 1


def test_stale_running_jobs_go_back_in_the_queue(conn):
    from hyrox_engine.worker import requeue_stale
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": REQUEST})
    with conn.cursor() as cur:
        cur.execute("""update ops.jobs set status = 'running', attempts = 1, locked_by = 'gone',
                              locked_at = now() - interval '20 minutes' where id = %s""", (jid,))
    assert requeue_stale(conn) >= 1
    assert job(conn, jid)[0] == "queued"
    with conn.cursor() as cur:  # leave the queue as we found it
        cur.execute("update ops.jobs set status = 'dead' where id = %s", (jid,))


class CoachFake:
    """Answers the weekly review with one change of `kind`; plan prompts go
    to the planner fake."""
    model = "fake-flash"

    def __init__(self, planner_fake, kind):
        self.planner_fake, self.kind, self.prompts = planner_fake, kind, []
        from hyrox_engine.gemini import Usage
        self.usage = Usage()

    def generate_json(self, system, prompt, schema, **kw):
        self.prompts.append(prompt)
        if not prompt.startswith("Weekly review"):
            return self.planner_fake.generate_json(system, prompt, schema, **kw)
        ids = schema["properties"]["changes"]["items"]["properties"]["session_ids"]["items"]["enum"]
        change = {"kind": self.kind, "group": "progress", "title": "Coach change",
                  "reason": "Sessions have been easy and fully done."}
        if self.kind == "scale_sessions":
            change.update(session_ids=ids[:1], factor=0.8)
        elif self.kind == "ease_sessions":  # lower intensity, same length
            change.update(kind="scale_sessions", session_ids=ids[:1], factor=1.0, rpe_cap=5)
        else:
            change.update(volume_factor=0.9)
        return {"summary": "A solid week.", "changes": [change]}


@pytest.mark.parametrize("kind", ["scale_sessions", "ease_sessions", "rebuild_ahead"])
def test_weekly_ai_review_suggests_and_applies_a_change(conn, monkeypatch, kind):
    import sys
    sys.path.insert(0, os.path.dirname(__file__))
    from datetime import date, timedelta
    from test_ai_planner import FakeGemini, reference
    from hyrox_engine import worker
    from hyrox_engine.ai_planner import GeminiPlanner
    from hyrox_engine.requests import parse_request

    uid, gid = make_user_and_goal(conn)
    allow_ai(conn, uid)
    request = {**REQUEST, "start_date": (date.today() - timedelta(days=date.today().weekday())).isoformat(),
               "race_date": (date.today() + timedelta(days=120)).isoformat()}
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": request})
    fake = CoachFake(FakeGemini(reference(parse_request(request))), kind)
    monkeypatch.setattr(worker, "_planner", GeminiPlanner(fake))
    assert run_once(conn, "test")
    pid = job(conn, jid)[1]["plan_id"]
    with conn.cursor() as cur:
        cur.execute("select plans.activate_plan(%s)", (pid,))
        cur.execute("""insert into ops.jobs (kind, user_id, payload) values ('feedback.evaluate', %s, %s::jsonb)
                       returning id""", (uid, json.dumps({"trigger": "weekly", "day": date.today().isoformat()})))
        ev = cur.fetchone()[0]
    assert run_once(conn, "test")
    status, result, err, _ = job(conn, ev)
    assert status == "succeeded", err
    assert result["source"] == "ai" and result["suggestions"] == 1
    assert any(p.startswith("Weekly review") for p in fake.prompts)
    with conn.cursor() as cur:
        cur.execute("""select id, rule_id, scope, change, evidence->>'week_summary' from engine.suggestions
                        where plan_id = %s""", (pid,))
        sid, rule_id, scope, change, summary = cur.fetchone()
        assert rule_id == "AI-1" and summary == "A solid week."
        cur.execute("update engine.suggestions set status = 'applying' where id = %s", (sid,))
        cur.execute("""insert into ops.jobs (kind, user_id, payload) values ('suggestion.apply', %s, %s::jsonb)
                       returning id""", (uid, json.dumps({"suggestion_id": str(sid)})))
        ap = cur.fetchone()[0]
    assert run_once(conn, "test")
    status, result, err, _ = job(conn, ap)
    assert status == "succeeded", err
    assert result["sessions_changed"] > 0
    if kind == "ease_sessions":
        with conn.cursor() as cur:
            cur.execute("""select max(s.target_rpe), max(b.target_rpe) from plans.sessions s
                             left join plans.blocks b on b.session_id = s.id
                            where s.id = any(%s::uuid[])""", (change["session_ids"],))
            session_rpe, block_rpe = cur.fetchone()
            assert session_rpe <= 5 and (block_rpe is None or block_rpe <= 5)
    if kind == "rebuild_ahead":
        # The rebuild went through Gemini, with the change in its context.
        outline = next(p for p in fake.prompts if '"coach_change"' in p)
        # Only the weeks ahead are asked for: this week already happened.
        assert '"week": 2,' in outline and "Write weeks 2 to" in outline
        assert not any("weeks 1 to" in p for p in fake.prompts[fake.prompts.index(outline) + 1:])


def test_an_easier_day_has_fewer_sets_too(conn):
    """The minutes on Today and the work listed under them shrink together."""
    from datetime import date, timedelta
    from hyrox_engine.feedback_db import _scale
    uid, gid = make_user_and_goal(conn)
    request = {**REQUEST, "start_date": date.today().isoformat(),
               "race_date": (date.today() + timedelta(days=120)).isoformat()}
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": request})
    assert run_once(conn, "test")
    pid = job(conn, jid)[1]["plan_id"]
    with conn.cursor() as cur:
        cur.execute("""select b.session_id, b.id from plans.blocks b join plans.sessions s on s.id = b.session_id
                         join plans.weeks w on w.id = s.week_id where w.plan_id = %s limit 1""", (pid,))
        sid, bid = cur.fetchone()
        cur.execute("update plans.sessions set target_minutes = 50 where id = %s", (sid,))
        # (sets, reps, metres, seconds) before, the factor, and after.
        for before, factor, after in (
                ((4, 8, None, None), 0.8, (3, 8, None, None)),
                ((3, 15, None, None), 0.8, (2, 15, None, None)),
                ((1, 8, None, None), 0.8, (1, 8, None, None)),
                ((3, 8, None, None), 1.1, (3, 8, None, None)),
                ((4, None, 25, None), 0.8, (3, None, 25, None)),  # a sled push never becomes 100 m
                ((None, None, 50, None), 0.8, (None, None, 50, None)),
                ((3, None, None, 30), 0.8, (2, None, None, 30)),  # nor a 30-second plank a minute
                ((4, None, 1000, None), 0.8, (4, None, 800, None)),
                ((None, None, 5000, None), 0.8, (None, None, 4000, None)),
                ((None, None, None, 1500), 0.8, (None, None, None, 1200))):
            cur.execute("update plans.blocks set sets = %s, reps = %s, distance_m = %s, duration_s = %s where id = %s",
                        (*before, bid))
            assert _scale(cur, [str(sid)], factor, "test", rpe_cap=6) == 1
            cur.execute("select sets, reps, distance_m, duration_s from plans.blocks where id = %s", (bid,))
            assert cur.fetchone() == after, before

        # And over a whole generated plan, no piece grows or disappears.
        pieces = """select b.id, b.sets, b.distance_m, b.duration_s from plans.blocks b
                      join plans.sessions s on s.id = b.session_id join plans.weeks w on w.id = s.week_id
                     where w.plan_id = %s order by b.id"""
        cur.execute(pieces, (pid,))
        old = cur.fetchall()
        cur.execute("""select s.id::text from plans.sessions s join plans.weeks w on w.id = s.week_id
                        where w.plan_id = %s""", (pid,))
        _scale(cur, [r[0] for r in cur.fetchall()], 0.8, "test", rpe_cap=6)
        cur.execute(pieces, (pid,))
        for was, now in zip(old, cur.fetchall(), strict=True):
            for a, b in zip(was[1:], now[1:], strict=True):
                assert (a is None) == (b is None) and (a is None or 0 < b <= a), (was, now)


def test_without_the_ai_consent_nothing_goes_to_gemini(conn, monkeypatch):
    """No answer or a taken-back one: the rules write the plan, review the
    week and rebuild, and Gemini is never called."""
    from datetime import date, timedelta
    from hyrox_engine import worker
    from hyrox_engine.ai_planner import GeminiPlanner

    sent = []

    class Recorder:
        model = "fake-flash"

        def generate_json(self, system, prompt, schema, **kw):
            sent.append(prompt)
            raise RuntimeError("not expected")

    monkeypatch.setattr(worker, "_planner", GeminiPlanner(Recorder()))
    never_asked, took_it_back = make_user_and_goal(conn), make_user_and_goal(conn)
    allow_ai(conn, took_it_back[0])
    with conn.cursor() as cur:
        cur.execute("update health.consents set revoked_at = now() where user_id = %s", (took_it_back[0],))
    monday = date.today() - timedelta(days=date.today().weekday())
    request = {**REQUEST, "start_date": monday.isoformat(), "race_date": (date.today() + timedelta(days=120)).isoformat()}
    for uid, gid in (never_asked, took_it_back):
        jid = enqueue(conn, uid, {"goal_id": str(gid), "request": request})
        assert run_once(conn, "test")
        status, result, err, _ = job(conn, jid)
        assert status == "succeeded", err
        assert result["generator"] == "template"
        assert result["ai"] == {"used": False, "reason": "the athlete hasn't agreed to AI"}
        pid = result["plan_id"]
        with conn.cursor() as cur:
            cur.execute("select plans.activate_plan(%s)", (pid,))
            cur.execute("""insert into ops.jobs (kind, user_id, payload) values ('feedback.evaluate', %s, %s::jsonb)
                           returning id""", (uid, json.dumps({"trigger": "weekly", "day": date.today().isoformat()})))
            review = cur.fetchone()[0]
        assert run_once(conn, "test")
        assert job(conn, review)[0] == "succeeded" and job(conn, review)[1]["source"] == "rules"
        change = {"op": "regenerate", "from_date": (monday + timedelta(days=7)).isoformat(), "volume_factor": 0.9}
        with conn.cursor() as cur:
            cur.execute("""insert into engine.suggestions (user_id, plan_id, rule_id, rule_group, scope, trigger, title,
                             reason, evidence, change, affects_from, affects_to, rules_version, plan_version, expires_at, status)
                           values (%s, %s, 'P2', 'progress', 'program', 'weekly', 't', 'r', '{}', %s::jsonb,
                                   current_date, current_date, 'v', 1,
                                   now() + interval '7 days', 'applying') returning id""", (uid, pid, json.dumps(change)))
            sid = cur.fetchone()[0]
            cur.execute("""insert into ops.jobs (kind, user_id, payload) values ('suggestion.apply', %s, %s::jsonb)
                           returning id""", (uid, json.dumps({"suggestion_id": str(sid)})))
            rebuild = cur.fetchone()[0]
        assert run_once(conn, "test")
        status, result, err, _ = job(conn, rebuild)
        assert status == "succeeded", err
        assert result["sessions_changed"] > 0
    assert sent == []


class FakeAPNs:
    def __init__(self, answers=None):
        self.answers, self.sent = answers or {}, []

    def send(self, token, environment, payload, **kw):
        self.sent.append((token, environment, payload))
        return self.answers.get(token, (200, None))


def test_logged_workout_queues_one_great_work_push_and_sends_it(conn):
    from datetime import date, datetime, timedelta, timezone
    from hyrox_engine import notify
    uid, gid = make_user_and_goal(conn)
    request = {**REQUEST, "start_date": (date.today() - timedelta(days=date.today().weekday())).isoformat(),
               "race_date": (date.today() + timedelta(days=120)).isoformat()}
    jid = enqueue(conn, uid, {"goal_id": str(gid), "request": request})
    assert run_once(conn, "test")
    pid = job(conn, jid)[1]["plan_id"]
    good, dead = "ab" * 32, "cd" * 32
    with conn.cursor() as cur:
        cur.execute("select plans.activate_plan(%s)", (pid,))
        for t in (good, dead):
            cur.execute("""insert into notify.devices (token, user_id, environment, timezone)
                           values (%s, %s, 'sandbox', 'UTC')""", (t, uid))
        cur.execute("""insert into training.workout_logs (user_id, plan_id, completed_at, status, kind,
                         duration_minutes, rpe, idempotency_key, source)
                       values (%s, %s, now(), 'completed', 'run', 40, 6, %s, 'manual')""", (uid, pid, str(uuid.uuid4())))
    for _ in range(2):  # a second log the same day: still one note
        with conn.cursor() as cur:
            cur.execute("""insert into ops.jobs (kind, user_id, payload) values ('feedback.evaluate', %s, %s::jsonb)
                           returning id""", (uid, json.dumps({"trigger": "log", "day": date.today().isoformat()})))
            ev = cur.fetchone()[0]
        assert run_once(conn, "test")
        assert job(conn, ev)[0] == "succeeded", job(conn, ev)[2]
    with conn.cursor() as cur:
        cur.execute("select kind, send_after > now(), body from notify.messages where user_id = %s", (uid,))
        rows = cur.fetchall()
    assert len(rows) == 1 and rows[0][0] in ("great_work", "streak") and rows[0][1]
    # Not due yet; then due (an hour on, 8 AM-safe since the zone is UTC).
    fake = FakeAPNs({dead: (410, "Unregistered")})
    assert notify.send_due(conn, fake) == 0 and not fake.sent
    later = datetime.now(timezone.utc) + timedelta(hours=14)
    assert notify.send_due(conn, fake, now=later) == 1
    assert {t for t, _, _ in fake.sent} == {good, dead}
    with conn.cursor() as cur:
        cur.execute("select status from notify.messages where user_id = %s", (uid,))
        assert cur.fetchone()[0] == "sent"
        cur.execute("select token from notify.devices where user_id = %s", (uid,))
        assert [r[0] for r in cur.fetchall()] == [good]  # Apple said the other is gone


def test_a_finished_plan_sends_one_push_at_once(conn):
    from datetime import date, datetime, timedelta, timezone
    from hyrox_engine import notify
    uid, gid = make_user_and_goal(conn)
    # A zone where it is about 3 AM now: quiet hours don't hold this one back.
    offset = (datetime.now(timezone.utc).hour - 3) % 24
    zone = f"Etc/GMT+{offset}" if offset <= 12 else f"Etc/GMT-{24 - offset}"
    with conn.cursor() as cur:
        cur.execute("insert into notify.devices (token, user_id, environment, timezone) values (%s, %s, 'sandbox', %s)",
                    ("12" * 32, uid, zone))
    request = {**REQUEST, "start_date": date.today().isoformat(),
               "race_date": (date.today() + timedelta(days=120)).isoformat()}
    plans = []
    for _ in range(2):
        jid = enqueue(conn, uid, {"goal_id": str(gid), "request": request})
        assert run_once(conn, "test")
        plans.append(job(conn, jid)[1]["plan_id"])
    with conn.cursor() as cur:  # the second is started before the push goes out
        cur.execute("select plans.activate_plan(%s)", (plans[1],))
    fake = FakeAPNs()
    assert notify.send_due(conn, fake) == 1
    body = fake.sent[0][2]
    assert body["kind"] == "plan_ready" and body["plan_id"] == plans[0]
    assert body["aps"]["alert"]["title"] == "Your plan is ready" and body["aps"]["sound"] == "default"
    assert notify.send_due(conn, fake) == 0


def test_without_a_phone_or_apns_nothing_piles_up(conn):
    from datetime import date
    from hyrox_engine import notify
    uid, _ = make_user_and_goal(conn)
    with conn.cursor() as cur:
        cur.execute("""insert into ops.jobs (kind, user_id, payload) values ('feedback.evaluate', %s, %s::jsonb)
                       returning id""", (uid, json.dumps({"trigger": "log", "day": date.today().isoformat()})))
    assert run_once(conn, "test")
    with conn.cursor() as cur:
        cur.execute("select count(*) from notify.messages where user_id = %s", (uid,))
        assert cur.fetchone()[0] == 0
        cur.execute("""insert into notify.devices (token, user_id, environment) values (%s, %s, 'production')""",
                    ("ef" * 32, uid))
        cur.execute("""insert into notify.messages (user_id, kind, ref, title, body)
                       values (%s, 'weekly_review', 'week:x', 'T', 'B')""", (uid,))
    notify.send_due(conn, sender=None)
    with conn.cursor() as cur:
        cur.execute("select status, error from notify.messages where user_id = %s", (uid,))
        assert cur.fetchone() == ("skipped", "apns not configured")


def test_new_five_k_time_updates_the_prediction_without_touching_sessions(conn):
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "name": "Chicago", "request": REQUEST})
    assert run_once(conn, "test")
    pid = job(conn, jid)[1]["plan_id"]
    with conn.cursor() as cur:
        cur.execute("select count(*) from plans.sessions where plan_id = %s", (pid,))
        sessions = cur.fetchone()[0]
        cur.execute("""insert into ops.jobs (kind, user_id, payload)
                       values ('plan.benchmark', %s, %s::jsonb) returning id""",
                    (uid, json.dumps({"plan_id": pid, "five_km_s": 1500})))
        bid = cur.fetchone()[0]
    assert run_once(conn, "test")
    status, result, err, _ = job(conn, bid)
    assert status == "succeeded", err
    assert result["total_seconds"] > 0
    with conn.cursor() as cur:
        cur.execute("select request->'benchmarks'->>'five_km_s', (prediction->>'total_seconds')::int "
                    "from plans.plans where id = %s", (pid,))
        five, total = cur.fetchone()
        assert five == "1500" and total == result["total_seconds"]
        cur.execute("select count(*) from plans.sessions where plan_id = %s", (pid,))
        assert cur.fetchone()[0] == sessions


def test_five_k_time_for_someone_elses_plan_is_refused(conn):
    uid, gid = make_user_and_goal(conn)
    jid = enqueue(conn, uid, {"goal_id": str(gid), "name": "Chicago", "request": REQUEST})
    assert run_once(conn, "test")
    pid = job(conn, jid)[1]["plan_id"]
    other, _ = make_user_and_goal(conn)
    with conn.cursor() as cur:
        cur.execute("""insert into ops.jobs (kind, user_id, payload)
                       values ('plan.benchmark', %s, %s::jsonb) returning id""",
                    (other, json.dumps({"plan_id": pid, "five_km_s": 1500})))
        bid = cur.fetchone()[0]
    assert run_once(conn, "test")
    assert job(conn, bid)[0] == "dead"


def test_drain_deletes_guests_left_behind_and_old_events(conn):
    from hyrox_engine.worker import drain

    gone, recent = make_user_and_goal(conn)[0], make_user_and_goal(conn)[0]
    with conn.cursor() as cur:
        cur.execute("update identity.users set left_at = now() - interval '31 days' where id = %s", (gone,))
        cur.execute("update identity.users set left_at = now() - interval '2 days' where id = %s", (recent,))
        for days in (91, 89):
            cur.execute("""insert into ops.outbox (aggregate, aggregate_id, event_type, payload, created_at)
                           values ('test', %s, %s, '{}', now() - make_interval(days => %s))""",
                        (recent, f"purge.{days}", days))
    drain(URL, "test")
    with conn.cursor() as cur:
        cur.execute("select id from identity.users where id = any(%s)", ([gone, recent],))
        assert cur.fetchall() == [(recent,)]
        cur.execute("select event_type from ops.outbox where event_type like 'purge.%%' and aggregate_id = %s", (recent,))
        assert cur.fetchall() == [("purge.89",)]


def test_older_plans_health_answers_get_encrypted_and_still_work(conn, monkeypatch):
    from hyrox_engine.health_box import HealthKeyMissing, open_request, seal_stored
    monkeypatch.delenv("HEALTH_DATA_KEY", raising=False)
    uid, gid = make_user_and_goal(conn)
    answers = {"constraints": {"avoid_body_areas": ["knee"]}, "athlete": {"age": 40}}
    enqueue(conn, uid, {"goal_id": str(gid), "name": "Chicago", "request": {**REQUEST, **answers}})
    assert run_once(conn, "test")

    def stored():
        with conn.cursor() as cur:
            cur.execute("select request from plans.plans where user_id = %s", (uid,))
            return cur.fetchone()[0]
    assert stored()["athlete"] == {"age": 40}
    assert seal_stored(conn) == 0, "no key, nothing changes"

    monkeypatch.setenv("HEALTH_DATA_KEY", "cd" * 32)
    while seal_stored(conn):
        pass
    sealed = stored()
    assert "athlete" not in sealed and "constraints" not in sealed
    assert sealed["days_per_week"] == 4
    assert open_request(sealed, uid) == {**REQUEST, **answers}

    monkeypatch.delenv("HEALTH_DATA_KEY")
    with pytest.raises(HealthKeyMissing):
        open_request(sealed, uid)
    with conn.cursor() as cur:  # later tests run without the key
        cur.execute("update plans.plans set request = null where request ? 'health_enc'")
