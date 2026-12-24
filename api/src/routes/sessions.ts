import { Hono } from "hono";
import { z } from "zod";
import { tx, type Db } from "../db.js";
import { ApiError, notFound } from "../errors.js";
import { blocksFor, loadPlanTree, SESSION_COLUMNS } from "../planTree.js";
import { uuidParam } from "./plans.js";

const PatchSession = z
  .object({
    status: z.enum(["planned", "skipped"]).optional(),
    scheduled_on: z.iso.date().optional(),
    // Why it was skipped; only together with status "skipped".
    skip_reason: z.string().trim().min(1).max(200).optional(),
  })
  .refine((b) => b.status !== undefined || b.scheduled_on !== undefined, { message: "nothing to change" })
  .refine((b) => b.skip_reason === undefined || b.status === "skipped", {
    message: "skip_reason needs status skipped",
    path: ["skip_reason"],
  });

function addDays(d: string, n: number): string {
  const t = new Date(`${d}T00:00:00Z`);
  t.setUTCDate(t.getUTCDate() + n);
  return t.toISOString().slice(0, 10);
}

export function sessionsRoutes(db: Db) {
  const app = new Hono();

  /**
   * Move or skip a session. A move stays inside its week (weekly load and the
   * week's rules were validated as a whole), before race day, and onto a day
   * with nothing else planned. Every change writes a plan version.
   */
  app.patch("/sessions/:id", async (c) => {
    const { userId } = c.get("caller");
    const id = uuidParam(c.req.param("id"));
    const body = PatchSession.parse(await c.req.json());

    const session = await tx(db, async (q) => {
      const { rows } = await q.query(
        `select ${SESSION_COLUMNS}, s.plan_id, p.status as plan_status, w.start_date as week_start, g.race_date
           from plans.sessions s
           join plans.plans p on p.id = s.plan_id
           join plans.weeks w on w.id = s.week_id
           join plans.goals g on g.id = p.goal_id
          where s.id = $1 and p.user_id = $2 and s.status <> 'removed'
          for update of s, p`,
        [id, userId],
      );
      const s = rows[0];
      if (!s) throw notFound("Session");
      if (s.plan_status === "archived") throw new ApiError(409, "conflict", "The plan is archived");

      const before = { status: s.status, scheduled_on: s.scheduled_on };
      const after = { status: body.status ?? s.status, scheduled_on: body.scheduled_on ?? s.scheduled_on };
      // Undoing a skip clears its reason; skipping again keeps the old one
      // unless a new one is sent.
      const reason = after.status === "skipped" ? (body.skip_reason ?? s.skip_reason) : null;
      if (after.status === before.status && after.scheduled_on === before.scheduled_on) {
        // Only the reason changed: not a plan change, so no new version.
        if (reason !== s.skip_reason) {
          await q.query("update plans.sessions set skip_reason = $2 where id = $1", [id, reason]);
        }
        return { ...s, skip_reason: reason };
      }

      if (after.scheduled_on !== before.scheduled_on) {
        const weekEnd = addDays(s.week_start, 6);
        if (after.scheduled_on < s.week_start || after.scheduled_on > weekEnd) {
          throw new ApiError(422, "outside_week", "Sessions can only move within their week");
        }
        if (s.race_date && after.scheduled_on >= s.race_date) {
          throw new ApiError(422, "after_race", "Sessions cannot move onto or after race day");
        }
        const { rows: clash } = await q.query(
          `select 1 from plans.sessions where plan_id = $1 and scheduled_on = $2 and id <> $3
              and status = 'planned' and type <> 'rest'`,
          [s.plan_id, after.scheduled_on, id],
        );
        if (clash[0]) throw new ApiError(409, "day_taken", "Another session is already planned that day");
      }

      await q.query(
        "update plans.sessions set status = $2, scheduled_on = $3, skip_reason = $4, source = 'edited' where id = $1",
        [id, after.status, after.scheduled_on, reason],
      );
      const { rows: v } = await q.query(
        "update plans.plans set current_version = current_version + 1 where id = $1 returning current_version",
        [s.plan_id],
      );
      const snapshot = await loadPlanTree(q, userId, s.plan_id);
      await q.query(
        `insert into plans.plan_versions (plan_id, version, created_by, snapshot, diff)
         values ($1, $2, 'user_edit', $3, $4)`,
        [s.plan_id, v[0].current_version, snapshot, { session_id: id, before, after }],
      );
      return { ...s, ...after, skip_reason: reason, source: "edited" };
    });

    const blocks = await blocksFor(db, [id]);
    const { plan_status: _p, week_start: _w, race_date: _r, ...out } = session;
    return c.json({ ...out, blocks: blocks.get(id) ?? [] });
  });

  return app;
}
