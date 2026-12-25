import { Hono } from "hono";
import { z } from "zod";
import { tx, type Db, type Tx } from "../db.js";
import { ApiError, notFound } from "../errors.js";
import { sealRequest } from "../healthBox.js";
import { loadPlanTree, ownPlan, PLAN_COLUMNS } from "../planTree.js";

const isoDate = z.iso.date();
const seconds = z.number().int().positive();

/** POST /v1/plans body. Mirrors the engine's plan.generate request. */
export const CreatePlan = z
  .object({
    name: z.string().trim().min(1).max(60).optional(),
    tier: z.enum(["finisher", "racer"]),
    start_date: isoDate.optional(),
    days_per_week: z.number().int().min(3).max(6).optional(),
    max_session_minutes: z.number().int().min(30).max(180).optional(),
    goal: z.object({
      type: z.enum(["finish", "target", "beat"]),
      target_seconds: z.number().int().min(2400).max(14400).optional(),
      race_date: isoDate.optional(),
      race_id: z.uuid().optional(),
      team_id: z.uuid().optional(),
      format: z.enum(["singles", "doubles", "relay"]).default("singles"),
      division: z.enum(["open", "pro"]).default("open"),
      weight_class: z.enum(["women", "men"]).default("men"),
    }),
    benchmarks: z
      .object({
        one_km_s: seconds.optional(),
        five_km_s: seconds.optional(),
        stations_s: z.partialRecord(z.enum(["1", "2", "3", "4", "5", "6", "7", "8"]), seconds).optional(),
      })
      .optional(),
    past_splits: z
      .object({
        runs: z.array(seconds).length(8),
        stations: z.array(seconds).length(8),
        roxzone: z.number().int().nonnegative(),
      })
      .optional(),
    // Injuries and limits. Health data: needs the health_data consent.
    constraints: z
      .object({
        avoid_body_areas: z.array(z.string().max(30)).max(20).optional(),
        avoid_exercises: z.array(z.string().max(40)).max(40).optional(),
        intensity_cap: z.number().int().min(1).max(10).optional(),
      })
      .optional(),
    // About the athlete, for the coach. Health data: needs the health_data consent.
    athlete: z
      .object({
        experience: z.enum(["first_race", "some_races", "many_races"]).optional(),
        age: z.number().int().min(13).max(100).optional(),
        height_cm: z.number().int().min(100).max(250).optional(),
        weight_kg: z.number().int().min(30).max(250).optional(),
        sex: z.enum(["men", "women"]).optional(),
      })
      .optional(),
    work_split: z.number().gt(0).max(1).optional(),
    relay_rounds: z.array(z.number().int().min(1).max(8)).max(8).optional(),
  })
  .refine((b) => b.goal.type === "finish" || b.goal.target_seconds !== undefined, {
    message: "target_seconds is required unless the goal is to finish",
    path: ["goal", "target_seconds"],
  })
  .refine((b) => b.goal.format !== "singles" || !b.goal.team_id, {
    message: "a singles goal has no team",
    path: ["goal", "team_id"],
  });

export type CreatePlanBody = z.infer<typeof CreatePlan>;

export const MAX_PLAN_BUILDS_PER_DAY = 10;

/** POST /v1/plans/:id/benchmarks body: a 5 km time, 10 to 120 minutes. */
export const SetBenchmarks = z.object({ five_km_s: z.number().int().min(600).max(7200) });

/** UTC date, shifted by days. The phone sends local dates, and US time
 * zones run up to a day behind UTC, so "the past" means before yesterday. */
export function utcDate(shiftDays = 0): string {
  return new Date(Date.now() + shiftDays * 86_400_000).toISOString().slice(0, 10);
}

async function hasConsent(q: Tx, userId: string, scope: string) {
  const { rows } = await q.query("select health.has_consent($1, $2) as ok", [userId, scope]);
  return rows[0]?.ok === true;
}

export function plansRoutes(db: Db, wakeWorker: () => Promise<void> = async () => {}) {
  const app = new Hono();

  // Create a goal and queue plan generation. Returns 202 with a job to poll.
  app.post("/plans", async (c) => {
    const { userId } = c.get("caller");
    const body = CreatePlan.parse(await c.req.json());
    const start = body.start_date ?? utcDate();
    if (start < utcDate(-1)) throw new ApiError(422, "invalid_request", "start_date is in the past");
    if (body.goal.race_date && body.goal.race_date <= start) {
      throw new ApiError(422, "invalid_request", "race_date must be after start_date");
    }
    const key = c.req.header("idempotency-key");
    const jobKey = key ? `plan.generate:${userId}:${key}` : null;

    const out = await tx(db, async (q) => {
      if (jobKey) {
        const { rows } = await q.query(
          "select id, payload->>'goal_id' as goal_id from ops.jobs where idempotency_key = $1",
          [jobKey],
        );
        if (rows[0]) return { job_id: rows[0].id, goal_id: rows[0].goal_id };
      }
      // Each build is a paid AI call, so an athlete gets a fair number a day.
      const { rows: recent } = await q.query(
        `select count(*)::int as n from ops.jobs
          where user_id = $1 and kind = 'plan.generate' and created_at > now() - interval '24 hours'`,
        [userId],
      );
      if (recent[0].n >= MAX_PLAN_BUILDS_PER_DAY) {
        throw new ApiError(429, "too_many_plans",
          `You've built ${MAX_PLAN_BUILDS_PER_DAY} plans in the last day. Try again tomorrow.`);
      }
      if ((body.constraints || body.athlete) && !(await hasConsent(q, userId, "health_data"))) {
        throw new ApiError(403, "consent_required", "Injuries, limits and body details need the health data consent");
      }
      if (body.athlete?.age !== undefined && body.athlete.age < 18) {
        // Under 18: private from the first time we know. Once only, so a
        // later change by the person stays.
        await q.query(
          `insert into profile.profiles (user_id, is_private, minor_private_at) values ($1, true, now())
           on conflict (user_id) do update set is_private = true, minor_private_at = now()
            where profile.profiles.minor_private_at is null`,
          [userId],
        );
      }
      if (body.goal.team_id) {
        const { rows } = await q.query(
          "select 1 from plans.team_members where team_id = $1 and user_id = $2",
          [body.goal.team_id, userId],
        );
        if (!rows[0]) throw notFound("Team");
      }
      const g = body.goal;
      const { rows: goal } = await q.query(
        `insert into plans.goals (user_id, race_id, team_id, race_date, format, division, weight_class,
                                  type, target_seconds)
         values ($1, $2, $3, $4, $5, $6, $7, $8, $9) returning id`,
        [userId, g.race_id ?? null, g.team_id ?? null, g.race_date ?? null, g.format, g.division,
         g.weight_class, g.type, g.target_seconds ?? null],
      );
      const goalId = goal[0].id as string;
      const request = {
        start_date: start,
        tier: body.tier,
        goal_type: g.type,
        goal_seconds: g.target_seconds ?? null,
        race_date: g.race_date ?? null,
        format: g.format,
        division: g.division,
        weight_class: g.weight_class,
        days_per_week: body.days_per_week ?? null,
        max_session_minutes: body.max_session_minutes ?? 90,
        benchmarks: body.benchmarks ?? {},
        past_splits: body.past_splits ?? null,
        constraints: body.constraints ?? {},
        ...(body.athlete ? { athlete: body.athlete } : {}),
        ...(body.work_split !== undefined ? { work_split: body.work_split } : {}),
        ...(body.relay_rounds ? { relay_rounds: body.relay_rounds } : {}),
      };
      const name = body.name ?? (g.race_date ? "Race plan" : "Training block");
      const { rows: job } = await q.query(
        `insert into ops.jobs (kind, user_id, payload, idempotency_key)
         values ('plan.generate', $1, $2, $3) returning id`,
        [userId, { goal_id: goalId, name, request: sealRequest(request, userId) }, jobKey],
      );
      return { job_id: job[0].id as string, goal_id: goalId };
    });
    // Usually finishes the job before we answer, so the app's first poll
    // already sees the draft. Never fails the request.
    await wakeWorker();
    return c.json(out, 202);
  });

  app.get("/plans", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query(
      `select ${PLAN_COLUMNS}, g.race_date, g.type as goal_type, g.target_seconds, g.format
         from plans.plans p join plans.goals g on g.id = p.goal_id
        where p.user_id = $1 and (p.status <> 'archived' or $2::boolean)
        order by (p.status = 'active') desc, p.created_at desc`,
      [userId, c.req.query("include_archived") === "true"],
    );
    return c.json({ plans: rows.map(({ goal_id: _g, ...r }) => r) });
  });

  app.get("/plans/:id", async (c) => {
    const { userId } = c.get("caller");
    return c.json(await loadPlanTree(db, userId, uuidParam(c.req.param("id"))));
  });

  // Accept a generated draft: it becomes the active plan (PLN-2).
  app.post("/plans/:id/accept", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    await tx(db, async (q) => {
      const plan = await ownPlan(q, userId, id, true);
      if (plan.status !== "draft") throw new ApiError(409, "conflict", "Only a draft plan can be accepted");
      await q.query("select plans.activate_plan($1)", [id]);
    });
    return c.json(await loadPlanTree(db, userId, id));
  });

  // Switch to another plan; the current one is paused, not lost (PLN-3).
  app.post("/plans/:id/activate", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    await tx(db, async (q) => {
      const plan = await ownPlan(q, userId, id, true);
      if (plan.status === "draft") throw new ApiError(409, "conflict", "Accept the draft first");
      if (plan.status === "archived") throw new ApiError(409, "conflict", "Archived plans cannot be activated");
      if (plan.status !== "active") await q.query("select plans.activate_plan($1)", [id]);
    });
    return c.json(await loadPlanTree(db, userId, id));
  });

  // A new 5 km time for a plan that exists (Progress and Profile). The
  // engine stores it and recomputes the prediction; the sessions stay.
  // Returns 202 with a job to poll, then GET /plans/:id has the prediction.
  app.post("/plans/:id/benchmarks", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    const body = SetBenchmarks.parse(await c.req.json());
    const out = await tx(db, async (q) => {
      await ownPlan(q, userId, id);
      const { rows } = await q.query(
        `insert into ops.jobs (kind, user_id, payload) values ('plan.benchmark', $1, $2) returning id`,
        [userId, { plan_id: id, five_km_s: body.five_km_s }],
      );
      return { job_id: rows[0].id as string };
    });
    await wakeWorker();
    return c.json(out, 202);
  });

  app.post("/plans/:id/archive", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    await tx(db, async (q) => {
      await ownPlan(q, userId, id, true);
      await q.query("update plans.plans set status = 'archived' where id = $1", [id]);
    });
    return c.json(await loadPlanTree(db, userId, id));
  });

  // Delete a plan that is not the active one. Its weeks, sessions and
  // suggestions go with it; logged workouts stay, unlinked (ON DELETE SET NULL).
  app.delete("/plans/:id", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    await tx(db, async (q) => {
      const plan = await ownPlan(q, userId, id, true);
      if (plan.status === "active") {
        throw new ApiError(409, "conflict", "Switch to another plan before deleting the active one");
      }
      // Unlink logged workouts first. Letting ON DELETE SET NULL do it trips
      // the log ownership trigger, which still sees a session_id whose
      // session is already gone.
      await q.query(
        `update training.workout_logs set plan_id = null, session_id = null
          where user_id = $2 and (plan_id = $1
             or session_id in (select s.id from plans.sessions s where s.plan_id = $1))`,
        [id, userId],
      );
      await q.query("delete from plans.plans where id = $1", [id]);
      // Each plan has its own goal; drop it unless something else still uses it.
      await q.query(
        `delete from plans.goals g where g.id = $1 and g.user_id = $2
            and not exists (select 1 from plans.plans p where p.goal_id = g.id)`,
        [plan.goal_id, userId],
      );
    });
    return c.body(null, 204);
  });

  return app;
}

export function uuidParam(v: string): string {
  if (!z.uuid().safeParse(v).success) throw notFound("Resource");
  return v;
}
