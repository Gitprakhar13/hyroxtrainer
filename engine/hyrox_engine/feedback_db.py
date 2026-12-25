"""Database side of the feedback loop: the feedback.evaluate and
suggestion.apply jobs, and the weekly review schedule.

feedback.evaluate  payload {"trigger": "log"|"daily"|"weekly", "day": "YYYY-MM-DD"}
    Recompute the athlete's state for that day, expire stale suggestions,
    run the rules and store new suggestions.
suggestion.apply   payload {"suggestion_id": uuid}
    Apply an accepted suggestion to the plan as a new plan version.

Every write happens in one transaction per job, so a failed job leaves the
plan as it was.
"""

from __future__ import annotations

import json
from datetime import date, datetime, timedelta, timezone

from .config import DEFAULT_CONFIG
from .feedback import (DEFAULT_FEEDBACK, DayMetrics, FeedbackConfig, LogRow, PlanContext, PlannedRow,
                       compute_state, evaluate)
from .model import SESSION_KINDS, Session, Week
from .program import rebuild_from
from .health_box import open_request
from .requests import parse_request

# Weekly review: Sunday from 6 PM US Eastern [Guess; user time zones later].
# An accepted change is waited for in the app, less long than a new plan.
REBUILD_BUDGET_S = 70
WEEKLY_TZ = "America/New_York"
WEEKLY_DOW = 7  # ISO Sunday
WEEKLY_HOUR = 18


def load_config(cur) -> FeedbackConfig:
    cur.execute("""select version, thresholds from engine.rule_config
                    where active_from <= now() order by active_from desc limit 1""")
    row = cur.fetchone()
    return FeedbackConfig.from_thresholds(row[1], row[0]) if row else DEFAULT_FEEDBACK


def _active_plan(cur, user_id):
    cur.execute("""select p.id, p.tier, p.request, p.current_version
                     from profile.profiles pr join plans.plans p on p.id = pr.active_plan_id
                    where pr.user_id = %s and p.status = 'active'""", (user_id,))
    return cur.fetchone()


def _planned(cur, plan_id, start: date, end: date) -> list[PlannedRow]:
    cur.execute(
        """select s.id::text, s.scheduled_on, s.type, s.target_minutes, s.target_rpe, s.is_key,
                  ph.type = 'taper',
                  exists (select 1 from training.workout_logs l
                           where l.session_id = s.id and l.status in ('completed', 'partial'))
             from plans.sessions s
             join plans.weeks w on w.id = s.week_id
             join plans.phases ph on ph.id = w.phase_id
            where s.plan_id = %s and s.status <> 'removed'
              and s.scheduled_on >= %s and s.scheduled_on < %s
            order by s.scheduled_on, s.created_at""",
        (plan_id, start, end))
    return [PlannedRow(*r) for r in cur.fetchall()]


def _logs(cur, user_id, start: date, end: date) -> list[LogRow]:
    cur.execute(
        """select l.completed_at::date, l.status, l.duration_minutes, l.rpe, l.avg_hr, l.distance_m,
                  l.pain_flag, l.session_id::text, s.type, s.target_rpe, l.kind
             from training.workout_logs l left join plans.sessions s on s.id = l.session_id
            where l.user_id = %s and l.completed_at >= %s and l.completed_at < %s
            order by l.completed_at""",
        (user_id, start, end + timedelta(days=1)))
    return [LogRow(*r) for r in cur.fetchall()]


def _metrics(cur, user_id, start: date, end: date) -> list[DayMetrics]:
    cur.execute("""select day, resting_hr, hrv_ms, sleep_minutes from metrics.daily_metrics
                    where user_id = %s and day >= %s and day <= %s order by day""",
                (user_id, start, end))
    return [DayMetrics(d, float(r) if r is not None else None, float(h) if h is not None else None, s)
            for d, r, h, s in cur.fetchall()]


def store_state(cur, user_id, plan_id, s) -> None:
    cur.execute(
        """insert into metrics.athlete_state
             (user_id, day, plan_id, acute_load, chronic_load, load_ratio, planned_load_7d, readiness,
              hrv_vs_baseline_pct, rhr_vs_baseline_bpm, low_recovery_days_14d, adherence_2w, adherence_4w,
              rpe_delta_wk1, rpe_delta_wk2, endurance_trend, endurance_change_pct, pain_flags_14d,
              computed_with)
           values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
           on conflict (user_id, day) do update set
             plan_id = excluded.plan_id, acute_load = excluded.acute_load,
             chronic_load = excluded.chronic_load, load_ratio = excluded.load_ratio,
             planned_load_7d = excluded.planned_load_7d, readiness = excluded.readiness,
             hrv_vs_baseline_pct = excluded.hrv_vs_baseline_pct,
             rhr_vs_baseline_bpm = excluded.rhr_vs_baseline_bpm,
             low_recovery_days_14d = excluded.low_recovery_days_14d,
             adherence_2w = excluded.adherence_2w, adherence_4w = excluded.adherence_4w,
             rpe_delta_wk1 = excluded.rpe_delta_wk1, rpe_delta_wk2 = excluded.rpe_delta_wk2,
             endurance_trend = excluded.endurance_trend,
             endurance_change_pct = excluded.endurance_change_pct,
             pain_flags_14d = excluded.pain_flags_14d, computed_with = excluded.computed_with,
             computed_at = now()""",
        (user_id, s.day, plan_id, s.acute_load, s.chronic_load, s.load_ratio, s.planned_load_7d,
         s.readiness, s.hrv_vs_baseline_pct, s.rhr_vs_baseline_bpm, s.low_recovery_days_14d,
         s.adherence_2w, s.adherence_4w, s.rpe_delta_wk1, s.rpe_delta_wk2, s.endurance_trend,
         s.endurance_change_pct, s.pain_flags_14d, s.computed_with))


def evaluate_job(conn, job: dict) -> dict:
    user_id = job["user_id"]
    payload = job["payload"] or {}
    trigger = payload.get("trigger", "daily")
    if trigger not in ("log", "daily", "weekly"):
        raise ValueError(f"unknown trigger {trigger}")
    today = date.fromisoformat(payload["day"]) if payload.get("day") else datetime.now(timezone.utc).date()

    with conn.transaction(), conn.cursor() as cur:
        cfg = load_config(cur)
        plan = _active_plan(cur, user_id)
        plan_id = plan[0] if plan else None
        logs = _logs(cur, user_id, today - timedelta(days=35), today)
        # Two weeks of mornings, each against the 60 days before it.
        metrics = _metrics(cur, user_id, today - timedelta(days=cfg.baseline_days + 14), today)
        planned = _planned(cur, plan_id, today - timedelta(days=28), today + timedelta(days=1)) if plan else []
        state = compute_state(today, logs, planned, metrics, cfg)
        store_state(cur, user_id, plan_id, state)
        if metrics:
            cur.execute("""insert into ops.audit_log (actor_type, actor_id, subject_user_id, action, resource, reason)
                           values ('engine', 'feedback.evaluate', %s, 'read', 'metrics.daily_metrics', %s)""",
                        (user_id, f"athlete state, trigger {trigger}"))

        cur.execute("""update engine.suggestions set status = 'expired', resolved_at = now()
                        where user_id = %s and status = 'pending' and expires_at < now()""", (user_id,))
        if not plan:
            return {"state_day": today.isoformat(), "suggestions": 0}

        plan_id, tier, request, version = plan
        request = open_request(request, user_id)
        cur.execute("""select rule_id from engine.suggestions
                        where plan_id = %s and status in ('pending', 'applying')""", (plan_id,))
        open_rules = {r[0] for r in cur.fetchall()}
        cur.execute("""select count(*) from engine.suggestions
                        where user_id = %s and created_at > now() - interval '7 days' and rule_id <> 'S1'""",
                    (user_id,))
        created_7d = cur.fetchone()[0]
        cur.execute("""select min(w.start_date) from plans.weeks w join plans.phases ph on ph.id = w.phase_id
                        where w.plan_id = %s and ph.type = 'taper'""", (plan_id,))
        taper_start = cur.fetchone()[0]
        days = (request or {}).get("days_per_week") or DEFAULT_CONFIG.tier(tier).default_days_per_week
        upcoming = [p for p in _planned(cur, plan_id, today, today + timedelta(days=15)) if not p.done]
        history = [p for p in planned if p.day < today]
        ctx = PlanContext(tier, DEFAULT_CONFIG.tier(tier).max_weekly_load_increase, days,
                          request is not None, taper_start, tuple(upcoming), tuple(history))

        drafts = evaluate(state, trigger, ctx, open_rules, created_7d, cfg)
        source = "rules"
        if trigger == "weekly":
            drafts, source = _ai_review(cur, user_id, request, state, ctx, drafts, today)
        stored = 0
        created: list[tuple[str, str, str]] = []
        for d in drafts:
            cur.execute(
                """insert into engine.suggestions
                     (user_id, plan_id, rule_id, rule_group, scope, trigger, title, reason, evidence, change,
                      affects_from, affects_to, affects_sessions, rules_version, plan_version, expires_at)
                   values (%s, %s, %s, %s, %s, %s, %s, %s, %s::jsonb, %s::jsonb, %s, %s, %s, %s, %s,
                           now() + make_interval(days => %s))
                   on conflict (plan_id, rule_id) where status in ('pending', 'applying') do nothing
                   returning id""",
                (user_id, plan_id, d.rule_id, d.group, d.scope, trigger, d.title, d.reason,
                 json.dumps(d.evidence), json.dumps(d.change), d.affects_from, d.affects_to,
                 d.affects_sessions, cfg.version, version, d.expires_in_days))
            row = cur.fetchone()
            if row:
                stored += 1
                created.append((str(row[0]), d.title, d.reason))
        summary = next((d.evidence.get("week_summary") for d in drafts if d.evidence.get("week_summary")), None)
        notified = _notify(conn, cur, user_id, trigger, today, logs, planned, created, summary)
    return {"state_day": today.isoformat(), "suggestions": stored, "source": source, "notifications": notified}


def _notify(conn, cur, user_id, trigger, today, logs, planned, created, summary) -> int:
    """Queue the coach's pushes. A failure here never undoes the evaluation."""
    from .notify import queue_after_evaluate
    try:
        with conn.transaction():  # a savepoint
            return queue_after_evaluate(cur, user_id, trigger, today, logs, planned, created, summary)
    except Exception as exc:
        from .log import log
        log("ERROR", f"Queueing coach notifications failed: {type(exc).__name__}: {exc}"[:300])
        return 0


def _ai_review(cur, user_id, request, state, ctx, drafts, today):
    """The weekly coach review by Gemini (coach.py), when it is configured."""
    from .worker import default_planner
    planner = default_planner()
    from .context import ai_allowed, load_context
    if planner is None or request is None or not ai_allowed(cur, user_id):
        return drafts, "rules"
    from .ai_planner import athlete_brief
    from .coach import weekly_review
    brief = athlete_brief(parse_request(request), None, load_context(cur, user_id, today))
    review = weekly_review(planner.client, brief, state, ctx, drafts, today)
    for d in review.drafts:
        if d.evidence.get("by") == "ai" and review.summary:
            d.evidence["week_summary"] = review.summary
    return review.drafts, review.source


# --- Applying an accepted suggestion -----------------------------------------

LOW_IMPACT_BLOCK = ("Easy bike, row or mobility", "Keep it conversational; skip anything that hurts.")


def _swap(cur, ids: list[str], reason: str) -> int:
    cur.execute(
        """update plans.sessions set type = 'recovery', kind = 'recovery',
                  title = 'Recovery (low impact)', target_rpe = 3,
                  target_minutes = least(target_minutes, 40), source = 'edited', rationale = %s
            where id = any(%s::uuid[]) and status = 'planned'
              and not exists (select 1 from training.workout_logs l where l.session_id = plans.sessions.id)
        returning id, target_minutes""",
        (reason, ids))
    rows = cur.fetchall()
    for sid, minutes in rows:
        cur.execute("delete from plans.blocks where session_id = %s", (sid,))
        cur.execute("""insert into plans.blocks (session_id, position, label, duration_s, target_rpe, notes)
                       values (%s, 1, %s, %s, 3, %s)""",
                    (sid, LOW_IMPACT_BLOCK[0], minutes * 60, LOW_IMPACT_BLOCK[1]))
    return len(rows)


def _scale(cur, ids: list[str], factor: float, reason: str, rpe_cap: int | None = None) -> int:
    """Shorter or longer by factor; with rpe_cap also easier: the session's
    and every step's target effort is capped (intensity, not just time)."""
    cur.execute(
        """update plans.sessions
              set target_minutes = least(240, greatest(15, (round(target_minutes * %s / 5.0) * 5)::int)),
                  target_rpe = case when %s::int is null then target_rpe else least(target_rpe, %s::int) end,
                  source = 'edited', rationale = coalesce(rationale, '') || ' ' || %s
            where id = any(%s::uuid[]) and status = 'planned'
              and not exists (select 1 from training.workout_logs l where l.session_id = plans.sessions.id)
        returning id""",
        (factor, rpe_cap, rpe_cap, f"Adjusted: {reason}", ids))
    changed = [r[0] for r in cur.fetchall()]
    if changed:
        cur.execute(
            """update plans.blocks
                  -- Sets of reps, short carries, sled pushes and holds get
                  -- shorter by doing fewer sets; longer pieces get shorter
                  -- themselves. A piece never grows on an easier day.
                  set sets = case when sets > 1 and coalesce(duration_s, 0) < 120 and coalesce(distance_m, 0) < 400
                                       and %s < 1
                                  then greatest(1, round(sets * %s))::smallint else sets end,
                      duration_s = case when duration_s is null or duration_s <= 60
                                             or (sets > 1 and duration_s < 120) then duration_s
                                        else greatest(60, (duration_s * %s)::int) end,
                      distance_m = case when distance_m is null or distance_m < 200
                                             or (sets > 1 and distance_m < 400) then distance_m
                                        else greatest(100, (round(distance_m * %s / 100.0) * 100)::int) end,
                      -- An easier step is also a slower one: about 8 percent off the pace.
                      target_pace_s_km = case when %s::int is not null and target_rpe > %s::int
                                                   and target_pace_s_km is not null
                                              then least(900, round(target_pace_s_km * 1.08))::int
                                              else target_pace_s_km end,
                      target_rpe = case when %s::int is null then target_rpe else least(target_rpe, %s::int) end
                where session_id = any(%s::uuid[])""",
            (factor, factor, factor, factor, rpe_cap, rpe_cap, rpe_cap, rpe_cap, changed))
    return len(changed)


def _done_weeks(cur, plan_id, from_date: date) -> list[Week]:
    """The stored plan's weeks before from_date, as planned and without
    steps: what a rebuild builds on. Warm-up days before week 1 don't count."""
    cur.execute(
        """select w.number, w.start_date, ph.type, w.is_deload, s.scheduled_on, s.type, s.title,
                  coalesce(s.target_minutes, 0), s.target_rpe, s.is_key
             from plans.weeks w
             join plans.phases ph on ph.id = w.phase_id
             left join plans.sessions s on s.week_id = w.id and s.status <> 'removed'
                                       and s.scheduled_on >= w.start_date
            where w.plan_id = %s and w.start_date < %s
            order by w.number, s.scheduled_on""", (plan_id, from_date))
    weeks: dict[int, Week] = {}
    for number, start, phase, deload, day, kind, title, minutes, rpe, key in cur.fetchall():
        week = weeks.setdefault(number, Week(number, start, phase, deload))
        if day is not None:
            week.sessions.append(Session(day, kind, title, minutes, rpe, "", [], key))
    return list(weeks.values())


def _ai_rebuild(cur, plan_id, req, from_date: date, change: dict):
    """Gemini rewrites the weeks from from_date with the change and the
    athlete's latest training and health in view. None (use the rule
    rebuild) when Gemini is off, the athlete hasn't agreed to AI, or its
    plan fails the guardrails."""
    from dataclasses import replace as dc_replace
    from .worker import default_planner
    planner = default_planner()
    if planner is None:
        return None
    from .context import ai_allowed, load_context
    from .generator import generate_plan
    cur.execute("select user_id from plans.plans where id = %s", (plan_id,))
    user_id = cur.fetchone()[0]
    if not ai_allowed(cur, user_id):
        return None
    if change.get("days_per_week"):
        req = dc_replace(req, days_per_week=change["days_per_week"])
    ctx = load_context(cur, user_id, date.today())
    ctx["coach_change"] = {
        "from": from_date.isoformat(),
        "volume_vs_original": change.get("volume_factor", 1.0),
        "days_per_week": change.get("days_per_week"),
        "why": change.get("reason"),
        "note": "Rewrite the weeks from this date with this change; earlier weeks already happened.",
    }
    done = _done_weeks(cur, plan_id, from_date)
    planner = planner.with_context(ctx, first_week=len(done) + 1, max_budget_s=REBUILD_BUDGET_S)
    plan = generate_plan(req, personalizer=planner, config=DEFAULT_CONFIG, done=done)
    from .log import log
    if plan.generator == "template":
        log("ERROR", "AI rebuild fell back to the rule rebuild", plan_id=str(plan_id),
            attempts=[a for a in plan.attempts if "attempt" in a])
        return None
    log("INFO", "AI rebuild stored", plan_id=str(plan_id), weeks_kept=len(done), weeks_written=len(plan.weeks) - len(done))
    return [w for w in plan.weeks if w.start_date >= from_date]


def _regenerate(cur, plan_id, request: dict | None, change: dict) -> int:
    if request is None:
        raise ValueError("plan has no stored request to rebuild from")
    req = parse_request(request)
    from_date = date.fromisoformat(change["from_date"])
    weeks = _ai_rebuild(cur, plan_id, req, from_date, change)
    if weeks is None:
        weeks = rebuild_from(req, from_date, change.get("volume_factor", 1.0), change.get("days_per_week"),
                             DEFAULT_CONFIG)
    # Drop the planned sessions being replaced (never ones already logged).
    cur.execute(
        """delete from plans.sessions s
            where s.plan_id = %s and s.scheduled_on >= %s and s.status = 'planned'
              and not exists (select 1 from training.workout_logs l where l.session_id = s.id)""",
        (plan_id, from_date))
    count = 0
    for week in weeks:
        cur.execute("select id from plans.weeks where plan_id = %s and number = %s", (plan_id, week.number))
        row = cur.fetchone()
        if row is None:
            continue  # the stored plan has no such week (should not happen: same skeleton)
        week_id = row[0]
        for s in week.sessions:
            if s.scheduled_on < from_date:
                continue
            cur.execute(
                """insert into plans.sessions (plan_id, week_id, scheduled_on, type, kind, title,
                                               target_minutes, target_rpe, is_key, rationale)
                   values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s) returning id""",
                (plan_id, week_id, s.scheduled_on, s.type, SESSION_KINDS[s.type], s.title, s.target_minutes,
                 s.target_rpe, s.is_key, s.rationale))
            sid = cur.fetchone()[0]
            count += 1
            for pos, b in enumerate(s.blocks, start=1):
                cur.execute(
                    """insert into plans.blocks (session_id, position, exercise_id, label, sets, reps,
                                                 distance_m, duration_s, load_kg, target_pace_s_km,
                                                 target_rpe, notes)
                       values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)""",
                    (sid, pos, b.exercise_id, b.label, b.sets, b.reps, b.distance_m, b.duration_s,
                     b.load_kg, b.target_pace_s_km, b.target_rpe, b.notes))
    if "days_per_week" in change:
        # Only this key: the stored health answers stay encrypted.
        cur.execute("update plans.plans set request = request || %s::jsonb where id = %s",
                    (json.dumps({"days_per_week": change["days_per_week"]}), plan_id))
    return count


def apply_job(conn, job: dict) -> dict:
    sid = (job["payload"] or {}).get("suggestion_id")
    if not sid:
        raise ValueError("suggestion_id is required")
    with conn.transaction(), conn.cursor() as cur:
        cur.execute(
            """select s.id, s.plan_id, s.change, s.reason, s.status, p.request, p.current_version
                 from engine.suggestions s join plans.plans p on p.id = s.plan_id
                where s.id = %s and s.user_id = %s for update of s, p""",
            (sid, job["user_id"]))
        row = cur.fetchone()
        if row is None:
            raise LookupError("suggestion not found for this user")
        _, plan_id, change, reason, status, request, version = row
        if status == "accepted":
            return {"plan_id": str(plan_id), "version": version, "already_applied": True}
        if status != "applying":
            raise ValueError(f"suggestion is {status}, not accepted")

        op = change.get("op")
        if op == "swap":
            changed = _swap(cur, change["session_ids"], reason)
        elif op == "scale":
            changed = _scale(cur, change["session_ids"], float(change["factor"]), reason, change.get("rpe_cap"))
        elif op == "regenerate":
            changed = _regenerate(cur, plan_id, open_request(request, job["user_id"]), change)
        else:
            raise ValueError(f"unknown change op {op}")

        cur.execute(
            """update plans.weeks w set planned_load = coalesce(
                   (select sum(s.target_minutes * coalesce(s.target_rpe, 0)) from plans.sessions s
                     where s.week_id = w.id and s.status <> 'removed'), 0)
                where w.plan_id = %s""", (plan_id,))
        new_version = version + 1
        cur.execute(
            """insert into plans.plan_versions (plan_id, version, created_by, suggestion_id, snapshot, diff)
               select %s, %s, 'suggestion', %s,
                      coalesce(jsonb_agg(jsonb_build_object(
                        'id', s.id, 'date', s.scheduled_on, 'type', s.type, 'title', s.title,
                        'target_minutes', s.target_minutes, 'target_rpe', s.target_rpe)
                        order by s.scheduled_on), '[]'::jsonb),
                      %s::jsonb
                 from plans.sessions s where s.plan_id = %s and s.status <> 'removed'""",
            (plan_id, new_version, sid, json.dumps({**change, "sessions_changed": changed}), plan_id))
        cur.execute("update plans.plans set current_version = %s where id = %s", (new_version, plan_id))
        cur.execute("""update engine.suggestions set status = 'accepted', resolved_at = now()
                        where id = %s""", (sid,))
        cur.execute(
            """insert into ops.outbox (aggregate, aggregate_id, event_type, payload)
               values ('plan', %s, 'plan.version_created', %s::jsonb)""",
            (plan_id, json.dumps({"version": new_version, "suggestion_id": str(sid), "op": op})))
    return {"plan_id": str(plan_id), "version": new_version, "sessions_changed": changed}


def schedule_weekly(conn) -> int:
    """Queue one weekly review per active plan, once per ISO week, from
    Sunday evening. Called on every drain (the sweep runs every 5 minutes)."""
    with conn.transaction(), conn.cursor() as cur:
        cur.execute(
            """with now_local as (select (now() at time zone %s) as t)
               insert into ops.jobs (kind, user_id, payload, idempotency_key)
               select 'feedback.evaluate', p.user_id,
                      jsonb_build_object('trigger', 'weekly', 'day', (n.t)::date),
                      'feedback.weekly:' || p.user_id || ':' || to_char(n.t, 'IYYY-IW')
                 from plans.plans p cross join now_local n
                where p.status = 'active'
                  and extract(isodow from n.t) = %s and extract(hour from n.t) >= %s
               on conflict (idempotency_key) do nothing""",
            (WEEKLY_TZ, WEEKLY_DOW, WEEKLY_HOUR))
        return cur.rowcount
