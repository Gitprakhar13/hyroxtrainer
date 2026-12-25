"""Job worker: claims jobs from ops.jobs (architecture doc, "How they talk").

    plan.generate       build a plan and store it as a draft
    feedback.evaluate   recompute the athlete state and run the adjustment rules
    suggestion.apply    apply an accepted suggestion as a new plan version
    plan.benchmark      a new 5 km time: store it and recompute the prediction

The feedback jobs live in feedback_db.py. Each drain also queues the weekly
reviews that are due.

    DATABASE_URL=postgres://... python -m hyrox_engine worker          # loop
    DATABASE_URL=postgres://... python -m hyrox_engine worker --once   # drain and exit
    DATABASE_URL=postgres://... python -m hyrox_engine serve           # HTTP, for Cloud Run

`serve` is for hosts that scale to zero: it drains the queue when the Core
API (or a scheduler, as a safety net for retries) calls POST /drain, so no
instance has to run between jobs.

Needs psycopg 3 (pip install "hyrox-engine[worker]"). The engine itself
stays dependency free; only this module talks to the database.

A job's payload is {"goal_id", "name", "request"}, where request is the JSON
that requests.parse_request reads. The job's result is {"plan_id"}.
"""

from __future__ import annotations

import json
import os
import socket
import sys
import tempfile
import time
import traceback

from datetime import datetime, timezone

from .config import DEFAULT_CONFIG
from .log import log
from .generator import GeneratedPlan, generate_plan
from .prediction import reprice
from .health_box import open_request, seal_request, seal_stored
from .requests import parse_request
from . import feedback_db, notify

KINDS = ["plan.generate", "feedback.evaluate", "suggestion.apply", "plan.benchmark"]

_planner = None


def default_planner():
    """Gemini planner from the environment, or None (rule plans only)."""
    global _planner
    if _planner is None:
        from .ai_planner import GeminiPlanner
        from .gemini import GeminiClient
        client, reason = GeminiClient.from_env_with_reason()
        budget = float(os.environ.get("GEMINI_BUDGET_S") or 110)
        _planner = GeminiPlanner(client, budget_s=budget) if client else False
        if client:
            log("INFO", "Gemini planner on", model=client.model, lite_model=client.lite_model, location=client.location, project=client.project,
                budget_s=budget)
        else:
            log("ERROR", f"Gemini planner OFF, plans come from the rule builder: {reason}")
    return _planner or None


def _connect(url: str):
    import psycopg  # imported here so the engine has no hard dependency

    options = {}
    ca = os.environ.get("DATABASE_CA_CERT")
    if ca:  # Check that it is the real database, not only encrypt.
        path = os.path.join(tempfile.gettempdir(), f"database-ca-{os.getpid()}.crt")
        if not os.path.exists(path):
            with open(path, "w", encoding="ascii") as f:
                f.write(ca)
        options = {"sslmode": "verify-full", "sslrootcert": path}
    # prepare_threshold=None: no server-side prepared statements, so the
    # connection also works through Supabase's connection pooler.
    return psycopg.connect(url, prepare_threshold=None, **options)


def requeue_stale(conn, minutes: int = 10) -> int:
    """Jobs left running by an instance that stopped (Cloud Run timeout or
    scale-down mid-job) go back in the queue, or die after their attempts."""
    with conn.transaction(), conn.cursor() as cur:
        cur.execute("""update ops.jobs
                          set status = case when attempts >= max_attempts then 'dead' else 'queued' end,
                              locked_by = null, last_error = coalesce(last_error, 'worker stopped mid-job')
                        where status = 'running' and locked_at < now() - make_interval(mins => %s)""",
                    (minutes,))
        return cur.rowcount


def claim(conn, worker_id: str):
    """Claim one ready job in its own transaction, so the claim (and the
    attempt count) survives a failure while processing it."""
    with conn.transaction(), conn.cursor() as cur:
        cur.execute("select id, kind, user_id, payload, attempts, max_attempts "
                    "from ops.claim_job(%s, %s)", (worker_id, KINDS))
        row = cur.fetchone()
    if not row:
        return None
    keys = ("id", "kind", "user_id", "payload", "attempts", "max_attempts")
    return dict(zip(keys, row))


def store_plan(cur, user_id, goal_id, name: str, plan: GeneratedPlan, request: dict | None = None) -> str:
    """Write the generated plan tree as a draft, with version 1."""
    d = plan.to_dict()
    if plan.targets is not None:
        t = plan.targets
        cur.execute(
            """insert into plans.segment_targets
                 (goal_id, run_seconds, station_seconds, roxzone_seconds, split_source, model_version)
               values (%s, %s, %s, %s, %s, %s)
               on conflict (goal_id) do update set
                 run_seconds = excluded.run_seconds, station_seconds = excluded.station_seconds,
                 roxzone_seconds = excluded.roxzone_seconds, split_source = excluded.split_source,
                 model_version = excluded.model_version, computed_at = now()""",
            (goal_id, list(t.run_seconds), list(t.station_seconds), t.roxzone_seconds,
             t.split_source, d["engine_version"]))

    cur.execute(
        """insert into plans.plans (user_id, goal_id, name, tier, status, start_date, end_date,
                                    generator, rules_version, model_version, request)
           values (%s, %s, %s, %s, 'draft', %s, %s, %s, %s, %s, %s::jsonb) returning id""",
        (user_id, goal_id, name, plan.request.tier, d["start_date"], d["end_date"],
         plan.generator, plan.rules_version, plan.model_version,
         json.dumps(request) if request is not None else None))
    plan_id = cur.fetchone()[0]

    phase_ids = {}
    for pos, ph in enumerate(plan.phases, start=1):
        cur.execute(
            """insert into plans.phases (plan_id, position, type, first_week, last_week, focus)
               values (%s, %s, %s, %s, %s, %s) returning id""",
            (plan_id, pos, ph.type, ph.first_week, ph.last_week, ph.focus))
        phase_ids[ph.type, ph.first_week] = cur.fetchone()[0]

    for week in plan.weeks_with_warmup():
        ph = plan.skeleton.phase_of(week.number)
        cur.execute(
            """insert into plans.weeks (plan_id, phase_id, number, start_date, planned_load, is_deload)
               values (%s, %s, %s, %s, %s, %s) returning id""",
            (plan_id, phase_ids[ph.type, ph.first_week], week.number, week.start_date,
             week.planned_load, week.is_deload))
        week_id = cur.fetchone()[0]
        for s in week.sessions:
            cur.execute(
                """insert into plans.sessions (plan_id, week_id, scheduled_on, type, kind, title,
                                               target_minutes, target_rpe, is_key, rationale)
                   values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s) returning id""",
                (plan_id, week_id, s.scheduled_on, s.type, s.kind, s.title, s.target_minutes,
                 s.target_rpe, s.is_key, s.rationale))
            session_id = cur.fetchone()[0]
            for pos, b in enumerate(s.blocks, start=1):
                cur.execute(
                    """insert into plans.blocks (session_id, position, exercise_id, label, sets, reps,
                                                 distance_m, duration_s, load_kg, target_pace_s_km,
                                                 target_rpe, notes)
                       values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)""",
                    (session_id, pos, b.exercise_id, b.label, b.sets, b.reps, b.distance_m,
                     b.duration_s, b.load_kg, b.target_pace_s_km, b.target_rpe, b.notes))

    cur.execute(
        """insert into plans.plan_versions (plan_id, version, created_by, snapshot)
           values (%s, 1, 'generator', %s::jsonb)""",
        (plan_id, json.dumps(d)))
    cur.execute(
        """insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
           values ('plan', %s, 'plan.generated', %s::jsonb)""",
        (plan_id, json.dumps({"user_id": str(user_id), "goal_id": str(goal_id),
                              "generator": plan.generator})))
    return str(plan_id)


def process(conn, job: dict, personalizer=None):
    if job["kind"] == "feedback.evaluate":
        return _finish(conn, job, feedback_db.evaluate_job(conn, job))
    if job["kind"] == "suggestion.apply":
        return _finish(conn, job, feedback_db.apply_job(conn, job))
    if job["kind"] == "plan.benchmark":
        return _finish(conn, job, benchmark(conn, job))
    return generate(conn, job, personalizer)


def _finish(conn, job: dict, result: dict) -> dict:
    with conn.transaction(), conn.cursor() as cur:
        cur.execute("update ops.jobs set status = 'succeeded', result = %s::jsonb, last_error = null, "
                    "locked_by = null where id = %s", (json.dumps(result), job["id"]))
    return result


def benchmark(conn, job: dict) -> dict:
    """Payload {"plan_id", "five_km_s"}. Saves the 5 km time on the plan's
    request and stores a fresh prediction (and targets, when the goal had
    none) without touching the sessions. Progress and Profile read it."""
    payload = job["payload"]
    five_km_s = int(payload["five_km_s"])
    with conn.transaction(), conn.cursor() as cur:
        cur.execute(
            """select p.tier, p.request, p.goal_id, g.type, g.target_seconds
                 from plans.plans p join plans.goals g on g.id = p.goal_id
                where p.id = %s and p.user_id = %s for update of p""",
            (payload["plan_id"], job["user_id"]))
        row = cur.fetchone()
        if row is None:
            raise LookupError("plan not found for this user")
        tier, request, goal_id, goal_type, target_seconds = row
        request = dict(request or {})
        request.setdefault("tier", tier)
        request.setdefault("goal_type", goal_type)
        if target_seconds and not request.get("goal_seconds"):
            request["goal_seconds"] = target_seconds
        cur.execute("""select run_seconds, station_seconds, roxzone_seconds, split_source
                         from plans.segment_targets where goal_id = %s""", (goal_id,))
        t = cur.fetchone()
        stored = dict(zip(("run_seconds", "station_seconds", "roxzone_seconds", "split_source"), t)) if t else None
        request, targets, prediction = reprice(request, five_km_s, stored, DEFAULT_CONFIG)
        if targets is not None and stored is None:
            cur.execute(
                """insert into plans.segment_targets
                     (goal_id, run_seconds, station_seconds, roxzone_seconds, split_source, model_version)
                   values (%s, %s, %s, %s, %s, 'benchmark')
                   on conflict (goal_id) do nothing""",
                (goal_id, list(targets.run_seconds), list(targets.station_seconds),
                 targets.roxzone_seconds, targets.split_source))
        cur.execute("update plans.plans set request = %s::jsonb, prediction = %s::jsonb where id = %s",
                    (json.dumps(request), json.dumps(prediction.to_dict() if prediction else None),
                     payload["plan_id"]))
    return {"plan_id": str(payload["plan_id"]),
            "total_seconds": prediction.total_seconds if prediction else None}


def generate(conn, job: dict, personalizer=None) -> str:
    payload = job["payload"]
    req = parse_request(open_request(payload["request"], job["user_id"]))
    personalizer = personalizer if personalizer is not None else default_planner()
    off = "Gemini is off"
    if personalizer is not None:
        from .context import ai_allowed
        with conn.transaction(), conn.cursor() as cur:
            if not ai_allowed(cur, job["user_id"]):
                personalizer, off = None, "the athlete hasn't agreed to AI"
    if personalizer is not None and hasattr(personalizer, "with_context"):
        from .context import load_context
        with conn.transaction(), conn.cursor() as cur:
            ctx = load_context(cur, job["user_id"], datetime.now(timezone.utc).date())
        personalizer = personalizer.with_context(ctx)
    usage = getattr(getattr(personalizer, "client", None), "usage", None)
    before = usage.to_dict() if usage is not None else None
    plan = generate_plan(req, personalizer=personalizer, config=DEFAULT_CONFIG)
    if usage is not None:
        after = usage.to_dict()
        plan.attempts.append({"usage": {k: after[k] - before[k] for k in after}})
    ai = ai_outcome(plan, None if personalizer is not None else off)
    if personalizer is not None and plan.generator == "template":
        log("ERROR", f"AI plan fell back to the rule plan: {ai['reason']}", job_id=str(job["id"]),
            attempts=[a for a in plan.attempts if "attempt" in a])
    elif personalizer is None:
        log("WARNING" if off == "Gemini is off" else "INFO", f"Plan built by the rule builder: {off}", job_id=str(job["id"]))
    else:
        log("INFO", "AI plan stored", job_id=str(job["id"]), generator=plan.generator,
            attempts=len([a for a in plan.attempts if "attempt" in a]))
    with conn.transaction(), conn.cursor() as cur:
        # The goal must still belong to the job's user (it may have been deleted).
        cur.execute("select 1 from plans.goals where id = %s and user_id = %s",
                    (payload["goal_id"], job["user_id"]))
        if cur.fetchone() is None:
            raise LookupError("goal not found for this user")
        plan_id = store_plan(cur, job["user_id"], payload["goal_id"],
                             payload.get("name") or "My Hyrox plan", plan,
                             seal_request(payload["request"], job["user_id"]))
        cur.execute("update ops.jobs set status = 'succeeded', result = %s::jsonb, last_error = null, "
                    "locked_by = null where id = %s",
                    (json.dumps({"plan_id": plan_id, "generator": plan.generator, "ai": ai}), job["id"]))
    try:  # the plan is saved either way
        with conn.transaction(), conn.cursor() as cur:
            notify.queue(cur, job["user_id"],
                         notify.plan_ready_message(plan_id, len(plan.weeks), datetime.now(timezone.utc)))
    except Exception as exc:
        log("ERROR", f"Queueing the plan push failed: {type(exc).__name__}: {exc}"[:300], job_id=str(job["id"]))
    return plan_id


def ai_outcome(plan: GeneratedPlan, off: str | None) -> dict:
    """Whether the AI wrote the plan and, if not, why, for the job result.
    `off`: why the AI wasn't asked, or None when it was."""
    if plan.generator.startswith("ai:"):
        return {"used": True}
    if off:
        return {"used": False, "reason": off}
    tries = [a for a in plan.attempts if "attempt" in a]
    if not tries:
        return {"used": False, "reason": "no AI attempt was made"}
    last = tries[-1]
    if last.get("error"):
        return {"used": False, "reason": f"{last['error']}: {last.get('detail', '')}"[:300]}
    codes = sorted({v["code"] for v in last.get("violations", [])})
    return {"used": False, "reason": f"broke guardrails after {len(tries)} tries: {', '.join(codes)}"}


def fail(conn, job: dict, exc: BaseException) -> None:
    """Retry with backoff (30 s, 2 min, 8 min, ...) until max_attempts, then dead.
    Bad requests (ValueError, KeyError) are not retried."""
    permanent = isinstance(exc, (ValueError, KeyError, LookupError))
    dead = permanent or job["attempts"] >= job["max_attempts"]
    delay = 30 * 4 ** (job["attempts"] - 1)
    msg = f"{type(exc).__name__}: {exc}"[:1000]
    with conn.transaction(), conn.cursor() as cur:
        cur.execute(
            """update ops.jobs set status = %s, last_error = %s, locked_by = null,
                      run_after = now() + make_interval(secs => %s)
                where id = %s""",
            ("dead" if dead else "queued", msg, 0 if dead else delay, job["id"]))
        if dead and job["kind"] == "suggestion.apply":
            # Hand the suggestion back so the athlete can try again.
            cur.execute("""update engine.suggestions set status = 'pending'
                            where id::text = %s and status = 'applying'""",
                        ((job["payload"] or {}).get("suggestion_id"),))


def run_once(conn, worker_id: str, personalizer=None) -> bool:
    """Process at most one job. Returns False when the queue was empty."""
    job = claim(conn, worker_id)
    if job is None:
        return False
    try:
        process(conn, job, personalizer)
    except Exception as exc:
        traceback.print_exc(file=sys.stderr)
        fail(conn, job, exc)
    return True


def main(argv: list[str]) -> int:
    url = os.environ.get("DATABASE_URL")
    if not url:
        sys.stderr.write("DATABASE_URL is not set\n")
        return 2
    worker_id = f"engine@{socket.gethostname()}:{os.getpid()}"
    poll = float(os.environ.get("WORKER_POLL_SECONDS", "2"))
    with _connect(url) as conn:
        conn.autocommit = True
        if "--once" in argv:
            feedback_db.schedule_weekly(conn)
            while run_once(conn, worker_id):
                _send_notifications(conn)
            _send_notifications(conn)
            return 0
        while True:
            if run_once(conn, worker_id):
                _send_notifications(conn)
            else:
                feedback_db.schedule_weekly(conn)
                _send_notifications(conn)
                time.sleep(poll)


def drain(url: str, worker_id: str, budget_seconds: float = 150.0) -> int:
    """Process ready jobs until the queue is empty or the time budget runs out.
    The budget only stops new jobs from starting: it leaves the last one time
    to finish inside Cloud Run's 300 s request timeout."""
    done = 0
    deadline = time.monotonic() + budget_seconds
    with _connect(url) as conn:
        conn.autocommit = True
        requeue_stale(conn)
        _purge(conn)
        feedback_db.schedule_weekly(conn)
        while time.monotonic() < deadline and run_once(conn, worker_id):
            done += 1
            # Now, not after the next job: someone may be waiting for a plan.
            _send_notifications(conn)
        _send_notifications(conn)
    return done


def _purge(conn) -> None:
    """Guests left behind 30 days ago, events older than 90 days, and the
    plan answers left in finished jobs. Never fails the drain."""
    try:
        with conn.transaction(), conn.cursor() as cur:
            cur.execute("select ops.purge_expired()")
            n = cur.fetchone()[0]
        if n:
            log("INFO", "Deleted guests that were left behind", count=n)
    except Exception as exc:
        log("ERROR", f"Purging old data failed: {type(exc).__name__}: {exc}"[:300])
    try:
        n = seal_stored(conn)
        if n:
            log("INFO", "Encrypted the health answers of older plans", count=n)
    except Exception as exc:
        log("ERROR", f"Encrypting older plans failed: {type(exc).__name__}: {exc}"[:300])


def _send_notifications(conn) -> None:
    """Coach pushes that are due (notify.py). Never fails the drain."""
    try:
        notify.send_due(conn)
    except Exception as exc:
        from .log import log
        log("ERROR", f"Sending notifications failed: {type(exc).__name__}: {exc}"[:300])


def serve(argv: list[str]) -> int:
    """HTTP mode: GET /health, POST /drain?wait=1 (Authorization: Bearer $WORKER_TOKEN)."""
    import hmac
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    url = os.environ.get("DATABASE_URL")
    token = os.environ.get("WORKER_TOKEN", "")
    if not url or not token:
        sys.stderr.write("DATABASE_URL and WORKER_TOKEN must be set\n")
        return 2
    if os.environ.get("DATABASE_CA_CERT"):
        # A certificate that doesn't fit must stop this version from
        # starting, so Cloud Run keeps the running one.
        _connect(url).close()
    worker_id = f"engine@{socket.gethostname()}:{os.getpid()}"
    import threading
    draining = threading.BoundedSemaphore(2)  # background drains per instance

    class Handler(BaseHTTPRequestHandler):
        def _send(self, status: int, body: dict) -> None:
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):  # noqa: N802
            # Cloud Run reserves /healthz; /health is the public check.
            if self.path in ("/health", "/healthz"):
                return self._send(200, {"ok": True})
            self._send(404, {"error": "not found"})

        def do_POST(self):  # noqa: N802
            path, _, query = self.path.partition("?")
            if path not in ("/drain", "/check/gemini", "/check/push"):
                return self._send(404, {"error": "not found"})
            given = self.headers.get("Authorization", "").removeprefix("Bearer ")
            if not hmac.compare_digest(given.encode(), token.encode()):
                return self._send(401, {"error": "unauthorized"})
            if path == "/check/push":
                from .notify import default_sender
                return self._send(200 if default_sender() else 503, {"ok": default_sender() is not None})
            if path == "/check/gemini":
                planner = default_planner()
                if planner is None:
                    from .gemini import GeminiClient
                    return self._send(503, {"ok": False, "error": GeminiClient.from_env_with_reason()[1]})
                try:
                    return self._send(200, planner.client.ping())
                except Exception as exc:
                    log("ERROR", f"Gemini check failed: {exc}")
                    return self._send(503, {"ok": False, "error": f"{type(exc).__name__}: {exc}"[:500]})
            if "wait=1" not in query:
                # Answer at once and drain in the background, for local runs
                # where the API calls the worker directly. On Cloud Run every
                # caller sends wait=1: the service has CPU (and is billed)
                # only while a request is open, so background work would
                # pause once we answer.
                if not draining.acquire(blocking=False):
                    return self._send(202, {"started": False, "reason": "busy"})
                def run():
                    try:
                        n = drain(url, worker_id, budget_seconds=240.0)
                        log("INFO", "Background drain finished", processed=n)
                    except Exception as exc:  # database unreachable
                        log("ERROR", f"Background drain failed: {type(exc).__name__}: {exc}"[:500])
                    finally:
                        draining.release()
                threading.Thread(target=run, daemon=True).start()
                return self._send(202, {"started": True})
            try:
                self._send(200, {"processed": drain(url, worker_id)})
            except Exception as exc:  # database unreachable
                traceback.print_exc(file=sys.stderr)
                self._send(503, {"error": type(exc).__name__})

        def log_message(self, fmt, *args):  # one line per request on stderr
            sys.stderr.write(f"{self.command} {self.path} {args[1] if len(args) > 1 else ''}\n")

    port = int(os.environ.get("PORT", "8080"))
    sys.stderr.write(f"engine worker listening on :{port}\n")
    default_planner()  # logs whether Gemini is on, and why not
    ThreadingHTTPServer(("", port), Handler).serve_forever()
    return 0
