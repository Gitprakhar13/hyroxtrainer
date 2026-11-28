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

    def post(token):
        req = urllib.request.Request(f"{base}/drain", method="POST", headers={"Authorization": f"Bearer {token}"})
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
