import { Hono } from "hono";
import { z } from "zod";
import { tx, type Db, type Tx } from "../db.js";
import { ApiError, notFound } from "../errors.js";
import type { WakeWorker } from "../worker.js";
import { utcDate, uuidParam } from "./plans.js";

/**
 * Activity feedback loop (architecture doc, "Activity tracking and feedback
 * into plans"): daily body signals in, the athlete state, and suggestions
 * the athlete accepts or declines. Nothing changes a plan without an accept.
 */

const Day = z
  .object({
    date: z.iso.date(),
    resting_hr: z.number().int().min(30).max(120).optional(),
    hrv_ms: z.number().min(5).max(300).optional(),
    sleep_minutes: z.number().int().min(0).max(1080).optional(),
    vo2max: z.number().min(10).max(90).optional(),
    active_energy_kcal: z.number().int().min(0).max(10000).optional(),
    sources: z.array(z.string().trim().min(1).max(40)).max(10).optional(),
  })
  .strict();
const UploadMetrics = z.object({ days: z.array(Day).min(1).max(60) }).strict();
const Decline = z.object({ reason: z.string().trim().max(200).optional() }).strict();
const Status = z.enum(["pending", "applying", "accepted", "declined", "expired", "all"]);

export const SUGGESTION_COLUMNS = `s.id, s.plan_id, s.rule_id, s.rule_group as "group", s.scope, s.title, s.reason,
  s.evidence, s.change, json_build_object('from', s.affects_from, 'to', s.affects_to,
  'sessions', s.affects_sessions) as affects, s.status, s.created_at, s.expires_at, s.resolved_at`;

/**
 * Queue a feedback.evaluate job for the user unless one with the same
 * trigger is already waiting (it will read the newest data when it runs).
 */
export async function queueEvaluate(q: Db | Tx, userId: string, trigger: "log" | "daily", day: string) {
  const { rows } = await q.query(
    `with existing as (
       select id from ops.jobs
        where kind = 'feedback.evaluate' and user_id = $1 and status = 'queued'
          and payload->>'trigger' = $2 and payload->>'day' = $3
        limit 1
     ), inserted as (
       insert into ops.jobs (kind, user_id, payload)
       select 'feedback.evaluate', $1, jsonb_build_object('trigger', $2::text, 'day', $3::text)
        where not exists (select 1 from existing)
       returning id
     )
     select id from inserted union all select id from existing`,
    [userId, trigger, day],
  );
  return rows[0].id as string;
}

/** The newest pending suggestion and today's readiness, for GET /today. */
export async function todayFeedback(db: Db, userId: string, planId: string, date: string) {
  const { rows: state } = await db.query(
    `select day as date, readiness as status, hrv_vs_baseline_pct, rhr_vs_baseline_bpm as resting_hr_vs_baseline_bpm
       from metrics.athlete_state where user_id = $1 and day = $2 and readiness is not null`,
    [userId, date],
  );
  const { rows: sugg } = await db.query(
    `select ${SUGGESTION_COLUMNS} from engine.suggestions s
      where s.user_id = $1 and s.plan_id = $2 and s.status = 'pending' and s.expires_at > now()
      order by case s.rule_group when 'safety' then 0 when 'goal' then 1 when 'adherence' then 2 else 3 end,
               s.created_at desc
      limit 1`,
    [userId, planId],
  );
  return { readiness: state[0] ?? null, suggestion: sugg[0] ?? null };
}

export function feedbackRoutes(db: Db, wakeWorker: WakeWorker = async () => {}) {
  const app = new Hono();

  // Daily body signals from the phone (Apple Health today). Needs the
  // health_sync consent, shown with its own terms screen.
  app.put("/me/daily-metrics", async (c) => {
    const { userId } = c.get("caller");
    const body = UploadMetrics.parse(await c.req.json());
    const latest = body.days.map((d) => d.date).sort().at(-1)!;
    if (latest > utcDate(1)) throw new ApiError(422, "invalid_request", "A date is in the future");

    const out = await tx(db, async (q) => {
      const { rows: ok } = await q.query("select health.has_consent($1, 'health_sync') as ok", [userId]);
      if (ok[0]?.ok !== true) {
        throw new ApiError(403, "consent_required", "Uploading health data needs the health_sync consent");
      }
      for (const d of body.days) {
        await q.query(
          `insert into metrics.daily_metrics (user_id, day, resting_hr, hrv_ms, sleep_minutes, vo2max,
              active_energy_kcal, sources)
           values ($1, $2, $3, $4, $5, $6, $7, $8)
           on conflict (user_id, day) do update set
             resting_hr = excluded.resting_hr, hrv_ms = excluded.hrv_ms,
             sleep_minutes = excluded.sleep_minutes, vo2max = excluded.vo2max,
             active_energy_kcal = excluded.active_energy_kcal, sources = excluded.sources,
             uploaded_at = now()`,
          [userId, d.date, d.resting_hr ?? null, d.hrv_ms ?? null, d.sleep_minutes ?? null,
           d.vo2max ?? null, d.active_energy_kcal ?? null, d.sources ?? []],
        );
      }
      const jobId = await queueEvaluate(q, userId, "daily", latest);
      return { stored: body.days.length, job_id: jobId };
    });
    await wakeWorker();
    return c.json(out);
  });

  app.get("/me/athlete-state", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query(
      `select day as date, plan_id, acute_load, chronic_load, load_ratio, planned_load_7d, readiness,
              hrv_vs_baseline_pct, rhr_vs_baseline_bpm, low_recovery_days_14d, adherence_2w, adherence_4w,
              rpe_delta_wk1, rpe_delta_wk2, endurance_trend, endurance_change_pct, pain_flags_14d,
              computed_at
         from metrics.athlete_state where user_id = $1 order by day desc limit 1`,
      [userId],
    );
    if (!rows[0]) throw notFound("Athlete state");
    return c.json(rows[0]);
  });

  app.get("/suggestions", async (c) => {
    const { userId } = c.get("caller");
    const status = Status.default("pending").parse(c.req.query("status"));
    const { rows } = await db.query(
      `select ${SUGGESTION_COLUMNS} from engine.suggestions s
        where s.user_id = $1 and ($2 = 'all' or s.status = $2)
          and (s.status <> 'pending' or s.expires_at > now())
        order by s.created_at desc limit 20`,
      [userId, status],
    );
    return c.json({ suggestions: rows });
  });

  // Accept: the engine applies it as a new plan version. 202 with a job.
  app.post("/suggestions/:id/accept", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    const out = await tx(db, async (q) => {
      const { rows } = await q.query(
        `select s.status, s.expires_at < now() as expired, p.status as plan_status
           from engine.suggestions s join plans.plans p on p.id = s.plan_id
          where s.id = $1 and s.user_id = $2 for update of s`,
        [id, userId],
      );
      const s = rows[0];
      if (!s) throw notFound("Suggestion");
      if (s.status === "applying" || s.status === "accepted") {
        // A retry of the same accept: return the job that is applying it.
        const { rows: job } = await q.query(
          `select id from ops.jobs where kind = 'suggestion.apply' and user_id = $1
             and payload->>'suggestion_id' = $2 order by created_at desc limit 1`,
          [userId, id],
        );
        if (job[0]) return { job_id: job[0].id as string };
      }
      if (s.status !== "pending" || s.expired || s.plan_status !== "active") {
        throw new ApiError(409, "not_pending", "This suggestion can no longer be accepted");
      }
      await q.query("update engine.suggestions set status = 'applying' where id = $1", [id]);
      const { rows: job } = await q.query(
        `insert into ops.jobs (kind, user_id, payload) values ('suggestion.apply', $1, $2) returning id`,
        [userId, { suggestion_id: id }],
      );
      return { job_id: job[0].id as string };
    });
    await wakeWorker();
    const { rows } = await db.query(`select ${SUGGESTION_COLUMNS} from engine.suggestions s where s.id = $1`, [id]);
    return c.json({ ...out, suggestion: rows[0] }, 202);
  });

  // "Make It Easier": the athlete eases today's session themselves, for
  // example after a bad night. Nothing about why is sent or stored. It runs
  // through the same job as an accepted suggestion, so it is a plan version.
  app.post("/sessions/:id/ease", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    const out = await tx(db, async (q) => {
      const { rows } = await q.query(
        `select s.plan_id, s.scheduled_on, s.status, p.status as plan_status, p.current_version,
                exists (select 1 from training.workout_logs l where l.session_id = s.id) as logged
           from plans.sessions s join plans.plans p on p.id = s.plan_id
          where s.id = $1 and p.user_id = $2 for update of p`,
        [id, userId],
      );
      const s = rows[0];
      if (!s) throw notFound("Session");
      // Tapped twice, or a retry: once easier is enough.
      const { rows: before } = await q.query(
        `select g.id, (select j.id from ops.jobs j where j.kind = 'suggestion.apply' and j.user_id = $1
                         and j.payload->>'suggestion_id' = g.id::text order by j.created_at desc limit 1) as job_id
           from engine.suggestions g
          where g.user_id = $1 and g.rule_id = 'ME-ease' and g.status in ('applying', 'accepted')
            and g.change->'session_ids' ? $2`,
        [userId, id],
      );
      if (before[0]?.job_id) return { job_id: before[0].job_id as string, suggestionId: before[0].id as string };
      const day = String(s.scheduled_on).slice(0, 10);
      if (s.plan_status !== "active" || s.status !== "planned" || s.logged || day < utcDate(-1) || day > utcDate(1)) {
        throw new ApiError(409, "not_today", "Only a workout still to do today can be made easier");
      }
      const { rows: made } = await q.query(
        `insert into engine.suggestions
           (user_id, plan_id, rule_id, rule_group, scope, trigger, title, reason, change, affects_from,
            affects_to, affects_sessions, status, rules_version, plan_version, expires_at)
         values ($1, $2, 'ME-ease', 'safety', 'today', 'daily', 'Make today easier',
                 'You chose an easier day.', $3, $4, $4, 1, 'applying', 'athlete', $5, now() + interval '1 day')
         returning id`,
        [userId, s.plan_id, { op: "scale", factor: 0.8, rpe_cap: 6, session_ids: [id] }, day, s.current_version],
      );
      const suggestionId = made[0].id as string;
      const { rows: job } = await q.query(
        `insert into ops.jobs (kind, user_id, payload) values ('suggestion.apply', $1, $2) returning id`,
        [userId, { suggestion_id: suggestionId }],
      );
      return { job_id: job[0].id as string, suggestionId };
    });
    await wakeWorker();
    const { rows } = await db.query(`select ${SUGGESTION_COLUMNS} from engine.suggestions s where s.id = $1`, [out.suggestionId]);
    return c.json({ job_id: out.job_id, suggestion: rows[0] }, 202);
  });

  app.post("/suggestions/:id/decline", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    const text = await c.req.text();
    let raw: unknown = {};
    try {
      raw = text ? JSON.parse(text) : {};
    } catch {
      throw new ApiError(400, "invalid_request", "Body is not valid JSON");
    }
    const body = Decline.parse(raw);
    const { rows } = await db.query(
      `update engine.suggestions s set status = 'declined', decline_reason = $3, resolved_at = now()
        where s.id = $1 and s.user_id = $2 and s.status = 'pending'
        returning ${SUGGESTION_COLUMNS}`,
      [id, userId, body.reason ?? null],
    );
    if (!rows[0]) {
      const { rows: exists } = await db.query("select 1 from engine.suggestions where id = $1 and user_id = $2", [id, userId]);
      if (!exists[0]) throw notFound("Suggestion");
      throw new ApiError(409, "not_pending", "This suggestion was already decided");
    }
    return c.json({ suggestion: rows[0] });
  });

  return app;
}
