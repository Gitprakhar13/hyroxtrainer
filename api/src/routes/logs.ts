import { Hono } from "hono";
import { z } from "zod";
import { tx, type Db, type Tx } from "../db.js";
import { ApiError, notFound } from "../errors.js";
import type { WakeWorker } from "../worker.js";
import { queueEvaluate } from "./feedback.js";
import { uuidParam } from "./plans.js";
import { notifyFollowersOfWorkout } from "./social.js";

const BlockResult = z.object({
  block_id: z.uuid().optional(),
  exercise_id: z.string().regex(/^[a-z0-9_]+$/).optional(),
  // Splits from the workout timer: a step, or the changeover (roxzone)
  // between a run and a station.
  kind: z.enum(["work", "changeover"]).default("work"),
  position: z.number().int().min(0).max(999).optional(),
  round: z.number().int().min(1).max(999).optional(),
  reps: z.number().int().nonnegative().optional(),
  distance_m: z.number().int().nonnegative().optional(),
  duration_s: z.number().int().nonnegative().optional(),
  load_kg: z.number().nonnegative().max(9999).optional(),
  pace_s_km: z.number().int().min(120).max(1200).optional(),
});

const LogFields = {
  status: z.enum(["completed", "partial", "skipped"]),
  duration_minutes: z.number().int().min(0).max(600),
  rpe: z.number().int().min(1).max(10),
  avg_hr: z.number().int().min(30).max(230),
  distance_m: z.number().int().nonnegative(),
  pain_flag: z.boolean(),
  notes: z.string().max(2000),
};

const CreateLog = z
  .object({
    session_id: z.uuid().optional(),
    completed_at: z.iso.datetime({ offset: true }),
    kind: z.enum(["run", "strength", "stations", "recovery", "rest", "other"]).optional(),
    status: LogFields.status,
    duration_minutes: LogFields.duration_minutes.optional(),
    rpe: LogFields.rpe.optional(),
    avg_hr: LogFields.avg_hr.optional(),
    distance_m: LogFields.distance_m.optional(),
    pain_flag: LogFields.pain_flag.default(false),
    notes: LogFields.notes.optional(),
    // Where the log came from: typed in, or a matched Apple Health workout.
    source: z.enum(["manual", "healthkit", "whoop", "oura"]).default("manual"),
    block_results: z.array(BlockResult).max(100).default([]),
  })
  .refine((b) => b.status === "skipped" || b.duration_minutes !== undefined, {
    message: "duration_minutes is required unless the session was skipped",
    path: ["duration_minutes"],
  });

const PatchLog = z
  .object({
    status: LogFields.status,
    duration_minutes: LogFields.duration_minutes,
    rpe: LogFields.rpe,
    avg_hr: LogFields.avg_hr.nullable(),
    distance_m: LogFields.distance_m.nullable(),
    pain_flag: LogFields.pain_flag,
    notes: LogFields.notes.nullable(),
    // Show this workout to followers, or hide it from them.
    share_with_followers: z.boolean(),
  })
  .partial()
  .strict();

const LOG_COLUMNS = `l.id, l.plan_id, l.session_id, l.completed_at, l.status, l.kind, l.duration_minutes,
  l.rpe, l.avg_hr, l.distance_m, l.pain_flag, l.notes, l.source, l.created_at, l.updated_at,
  training.session_load(l.duration_minutes, l.rpe) as load,
  coalesce((select social.shares_log(l.source, l.shared, p.privacy)
              from profile.profiles p where p.user_id = l.user_id), false) as followers_see`;

/** Most logs one GET /logs answer holds; next_cursor continues from there. */
const LOGS_PAGE = 200;

export async function loadLogs(q: Db | Tx, userId: string, where: string, params: unknown[]) {
  const { rows } = await q.query(
    `select ${LOG_COLUMNS} from training.workout_logs l where l.user_id = $1 and ${where}
      order by l.completed_at desc, l.id desc limit ${LOGS_PAGE}`,
    [userId, ...params],
  );
  if (!rows.length) return rows;
  const { rows: results } = await q.query(
    `select id, log_id, block_id, exercise_id, kind, position, round, reps, distance_m, duration_s, load_kg, pace_s_km
       from training.block_results where log_id = any($1) order by position nulls last, id`,
    [rows.map((r) => r.id)],
  );
  return rows.map((r) => ({
    ...r,
    block_results: results.filter((b) => b.log_id === r.id).map(({ log_id: _l, ...b }) => b),
  }));
}

export function logsRoutes(db: Db, wakeWorker: WakeWorker = async () => {}) {
  const app = new Hono();

  /**
   * Log a session. Idempotency-Key is required so an offline retry from the
   * phone returns the first log instead of writing a second one.
   */
  app.post("/logs", async (c) => {
    const { userId } = c.get("caller");
    const key = c.req.header("idempotency-key");
    if (!key || key.length > 100) {
      throw new ApiError(400, "idempotency_key_required", "Send an Idempotency-Key header (up to 100 characters)");
    }
    const body = CreateLog.parse(await c.req.json());

    const { id, created } = await tx(db, async (q) => {
      const existing = await q.query(
        "select id from training.workout_logs where user_id = $1 and idempotency_key = $2",
        [userId, key],
      );
      if (existing.rows[0]) return { id: existing.rows[0].id as string, created: false };
      // The person deleted this workout: a retry, or another look at Apple
      // Health, doesn't bring it back.
      const removed = await q.query(
        "select 1 from training.removed_logs where user_id = $1 and idempotency_key = $2",
        [userId, key],
      );
      if (removed.rows[0]) return { id: null, created: false };

      let planId: string | null = null;
      let kind = body.kind ?? "other";
      const blockIds = new Set<string>();
      if (body.session_id) {
        const { rows } = await q.query(
          `select s.plan_id, s.kind from plans.sessions s join plans.plans p on p.id = s.plan_id
            where s.id = $1 and p.user_id = $2`,
          [body.session_id, userId],
        );
        if (!rows[0]) throw notFound("Session");
        planId = rows[0].plan_id;
        kind = body.kind ?? rows[0].kind;
        const { rows: blocks } = await q.query("select id from plans.blocks where session_id = $1", [body.session_id]);
        blocks.forEach((b) => blockIds.add(b.id));
      } else {
        const { rows } = await q.query("select active_plan_id from profile.profiles where user_id = $1", [userId]);
        planId = rows[0]?.active_plan_id ?? null;
      }

      const { rows } = await q.query(
        `insert into training.workout_logs (user_id, plan_id, session_id, completed_at, status, kind,
            duration_minutes, rpe, avg_hr, distance_m, pain_flag, notes, idempotency_key, source)
         values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
         on conflict (user_id, idempotency_key) do nothing
         returning id`,
        [userId, planId, body.session_id ?? null, body.completed_at, body.status, kind,
         body.duration_minutes ?? null, body.rpe ?? null, body.avg_hr ?? null, body.distance_m ?? null,
         body.pain_flag, body.notes ?? null, key, body.source],
      );
      if (!rows[0]) {
        // Lost a race with a concurrent retry of the same request.
        const again = await q.query(
          "select id from training.workout_logs where user_id = $1 and idempotency_key = $2",
          [userId, key],
        );
        return { id: again.rows[0].id as string, created: false };
      }
      const logId = rows[0].id as string;
      for (const r of body.block_results) {
        await q.query(
          `insert into training.block_results (log_id, block_id, exercise_id, kind, position, round, reps,
              distance_m, duration_s, load_kg, pace_s_km)
           values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)`,
          // The coach may have rewritten the session while it was being done:
          // the split is kept, without the link to a block that's gone.
          [logId, r.block_id && blockIds.has(r.block_id) ? r.block_id : null, r.exercise_id ?? null, r.kind,
           r.position ?? null, r.round ?? null, r.reps ?? null, r.distance_m ?? null, r.duration_s ?? null,
           r.load_kg ?? null, r.pace_s_km ?? null],
        );
      }
      // New evidence for the adjustment rules (pain flags, skipped sessions).
      await queueEvaluate(q, userId, "log", body.completed_at.slice(0, 10));
      // Followers hear about a finished workout (social.ts decides who).
      await notifyFollowersOfWorkout(q, userId, logId);
      return { id: logId, created: true };
    });
    if (!id) return c.body(null, 204);
    if (created && body.pain_flag) await wakeWorker();

    const [log] = await loadLogs(db, userId, "l.id = $2", [id]);
    return c.json(log, created ? 201 : 200);
  });

  // Newest first, LOGS_PAGE at a time. ?cursor=<next_cursor> continues
  // after that log, so the whole history can be read.
  app.get("/logs", async (c) => {
    const { userId } = c.get("caller");
    const from = z.iso.date().optional().parse(c.req.query("from"));
    const to = z.iso.date().optional().parse(c.req.query("to"));
    const raw = c.req.query("cursor");
    const cursor = raw === undefined ? null : uuidParam(raw);
    if (cursor) {
      const { rows } = await db.query("select 1 from training.workout_logs where id = $1 and user_id = $2", [cursor, userId]);
      if (!rows[0]) throw notFound("Cursor");
    }
    const logs = await loadLogs(
      db,
      userId,
      `($2::date is null or l.completed_at >= $2::date) and ($3::date is null or l.completed_at < $3::date + 1)
       and ($4::uuid is null or (l.completed_at, l.id) <
            (select a.completed_at, a.id from training.workout_logs a where a.id = $4 and a.user_id = $1))`,
      [from ?? null, to ?? null, cursor],
    );
    return c.json({ logs, next_cursor: logs.length === LOGS_PAGE ? logs.at(-1)!.id : null });
  });

  app.patch("/logs/:id", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    const body = PatchLog.parse(await c.req.json());
    const { share_with_followers: shared, ...rest } = body;
    const fields = Object.entries({ ...rest, shared }).filter(([, v]) => v !== undefined);
    if (fields.length) {
      const sets = fields.map(([k], i) => `${k} = $${i + 3}`).join(", ");
      const { rowCount } = await db.query(
        `update training.workout_logs set ${sets} where id = $1 and user_id = $2`,
        [id, userId, ...fields.map(([, v]) => v)],
      );
      if (!rowCount) throw notFound("Log");
      if (shared === false) await forgetPushes(db, id, "workout:%");
    }
    const [log] = await loadLogs(db, userId, "l.id = $2", [id]);
    if (!log) throw notFound("Log");
    if (fields.length && (body.pain_flag !== undefined || body.rpe !== undefined || body.status !== undefined)) {
      await queueEvaluate(db, userId, "log", new Date(log.completed_at).toISOString().slice(0, 10));
      if (body.pain_flag) await wakeWorker();
    }
    return c.json(log);
  });

  // Delete a workout for good: its splits and reactions, the event, and
  // what followers were sent about it.
  app.delete("/logs/:id", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    await tx(db, async (q) => {
      const { rows } = await q.query(
        `delete from training.workout_logs where id = $1 and user_id = $2 returning completed_at, idempotency_key`,
        [id, userId],
      );
      if (!rows[0]) throw notFound("Log");
      if (rows[0].idempotency_key) {
        await q.query(
          "insert into training.removed_logs (user_id, idempotency_key) values ($1, $2) on conflict do nothing",
          [userId, rows[0].idempotency_key],
        );
      }
      await forgetPushes(q, id, "%");
      await q.query("delete from ops.outbox where aggregate = 'workout_log' and aggregate_id = $1", [id]);
      // Training load and readiness without it.
      await queueEvaluate(q, userId, "log", (rows[0].completed_at as Date).toISOString().slice(0, 10));
    });
    return c.body(null, 204);
  });

  /** Drop the pushes, sent or waiting, about a workout. */
  async function forgetPushes(q: Db | Tx, logId: string, ref: string) {
    await q.query(
      "delete from notify.messages where kind = 'social' and data ->> 'log_id' = $1 and ref like $2",
      [logId, ref],
    );
  }

  return app;
}
