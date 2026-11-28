import { Hono } from "hono";
import type { Db } from "../db.js";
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
