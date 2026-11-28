import { Hono } from "hono";
import { z } from "zod";
import { tx, type Db } from "../db.js";
import { notFound } from "../errors.js";
import { uuidParam } from "./plans.js";

export function meRoutes(db: Db) {
  const app = new Hono();

  app.get("/me", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query(
      `select u.id, u.is_guest, u.email, u.created_at, p.username, p.display_name, p.units, p.tier,
              p.division, p.active_plan_id
         from identity.users u left join profile.profiles p on p.user_id = u.id
        where u.id = $1`,
      [userId],
    );
    return c.json(rows[0]);
  });

  // Consents (health data, AI processing, friend sharing, and health_sync
  // for the daily health summary upload). One live grant
  // per scope; revoking keeps the row for the record.
  const Scope = z.enum(["health_data", "ai_processing", "friend_sharing", "health_sync"]);
  const Grant = z.object({ scope: Scope, policy_version: z.string().trim().min(1).max(20) });

  app.get("/me/consents", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query(
      `select scope, policy_version, granted_at from health.consents
        where user_id = $1 and revoked_at is null order by scope`,
      [userId],
    );
    return c.json({ consents: rows });
  });

  app.post("/me/consents", async (c) => {
    const { userId } = c.get("caller");
    const body = Grant.parse(await c.req.json());
    const { rows } = await db.query(
      `with existing as (
         select scope, policy_version, granted_at from health.consents
          where user_id = $1 and scope = $2 and revoked_at is null
       ), inserted as (
         insert into health.consents (user_id, scope, policy_version)
         select $1, $2, $3 where not exists (select 1 from existing)
         returning scope, policy_version, granted_at
       )
       select * from inserted union all select * from existing`,
      [userId, body.scope, body.policy_version],
    );
    return c.json(rows[0], 201);
  });

  app.delete("/me/consents/:scope", async (c) => {
    const { userId } = c.get("caller");
    const scope = Scope.parse(c.req.param("scope"));
    await tx(db, async (q) => {
      await q.query(
        "update health.consents set revoked_at = now() where user_id = $1 and scope = $2 and revoked_at is null",
        [userId, scope],
      );
      if (scope === "health_sync") {
        // The terms promise that turning sharing off deletes the uploaded
        // daily summaries and the readiness derived from them.
        await q.query("delete from metrics.daily_metrics where user_id = $1", [userId]);
        await q.query(
          `update metrics.athlete_state set readiness = null, hrv_vs_baseline_pct = null,
                  rhr_vs_baseline_bpm = null, low_recovery_days_14d = 0 where user_id = $1`,
          [userId],
        );
      }
    });
    return c.body(null, 204);
  });

  // Poll a queued job (plan generation today; exports and deletes later).
  app.get("/jobs/:id", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query(
      `select id, kind, status, attempts, result, created_at, updated_at,
              case when status in ('dead', 'failed') then 'The job could not be completed' end as error
         from ops.jobs where id = $1 and user_id = $2`,
      [uuidParam(c.req.param("id")), userId],
    );
    if (!rows[0]) throw notFound("Job");
    // queued and running both mean "still working" to the app.
    return c.json(rows[0]);
  });

  return app;
}
