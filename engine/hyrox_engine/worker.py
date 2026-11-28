"""Job worker: claims plan.generate jobs from ops.jobs, builds the plan and
stores it as a draft (architecture doc, "How they talk").

    DATABASE_URL=postgres://... python -m hyrox_engine worker          # loop
    DATABASE_URL=postgres://... python -m hyrox_engine worker --once   # one job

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
import time
import traceback

from .config import DEFAULT_CONFIG
from .generator import GeneratedPlan, generate_plan
from .requests import parse_request

KINDS = ["plan.generate"]


def _connect(url: str):
    import psycopg  # imported here so the engine has no hard dependency

    return psycopg.connect(url)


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


def store_plan(cur, user_id, goal_id, name: str, plan: GeneratedPlan) -> str:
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
                                    generator, rules_version, model_version)
           values (%s, %s, %s, %s, 'draft', %s, %s, %s, %s, %s) returning id""",
        (user_id, goal_id, name, plan.request.tier, d["start_date"], d["end_date"],
         plan.generator, plan.rules_version, plan.model_version))
    plan_id = cur.fetchone()[0]

    phase_ids = {}
    for pos, ph in enumerate(plan.phases, start=1):
        cur.execute(
            """insert into plans.phases (plan_id, position, type, first_week, last_week, focus)
               values (%s, %s, %s, %s, %s, %s) returning id""",
            (plan_id, pos, ph.type, ph.first_week, ph.last_week, ph.focus))
        phase_ids[ph.type, ph.first_week] = cur.fetchone()[0]

    for week in plan.weeks:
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


def process(conn, job: dict, personalizer=None) -> str:
    payload = job["payload"]
    req = parse_request(payload["request"])
    plan = generate_plan(req, personalizer=personalizer, config=DEFAULT_CONFIG)
    with conn.transaction(), conn.cursor() as cur:
        # The goal must still belong to the job's user (it may have been deleted).
        cur.execute("select 1 from plans.goals where id = %s and user_id = %s",
                    (payload["goal_id"], job["user_id"]))
        if cur.fetchone() is None:
            raise LookupError("goal not found for this user")
        plan_id = store_plan(cur, job["user_id"], payload["goal_id"],
                             payload.get("name") or "My Hyrox plan", plan)
        cur.execute("update ops.jobs set status = 'succeeded', result = %s::jsonb, last_error = null, "
                    "locked_by = null where id = %s",
                    (json.dumps({"plan_id": plan_id, "generator": plan.generator}), job["id"]))
    return plan_id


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
            while run_once(conn, worker_id):
                pass
            return 0
        while True:
            if not run_once(conn, worker_id):
                time.sleep(poll)
