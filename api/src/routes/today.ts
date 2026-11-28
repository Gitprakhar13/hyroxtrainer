import { Hono } from "hono";
import { z } from "zod";
import type { Db } from "../db.js";
import { blocksFor, SESSION_COLUMNS } from "../planTree.js";
import { todayFeedback } from "./feedback.js";
import { loadLogs } from "./logs.js";
import { utcDate } from "./plans.js";

export function todayRoutes(db: Db) {
  const app = new Hono();

  /**
   * Everything the Today tab needs in one call. The phone sends its local
   * date (?date=YYYY-MM-DD), since the server does not know the time zone.
   * readiness comes from the athlete state for that date (null without
   * uploaded health data); suggestion is the most important pending one.
   */
  app.get("/today", async (c) => {
    const { userId } = c.get("caller");
    const date = z.iso.date().default(utcDate()).parse(c.req.query("date"));

    const { rows: plans } = await db.query(
      `select p.id, p.name, p.status, p.start_date, p.end_date, g.race_date, g.target_seconds
         from profile.profiles pr
         join plans.plans p on p.id = pr.active_plan_id
         join plans.goals g on g.id = p.goal_id
        where pr.user_id = $1`,
      [userId],
    );
    const plan = plans[0];
    if (!plan) return c.json({ date, plan: null, week: null, sessions: [], next_session: null, logs: [], readiness: null, suggestion: null });

    const { rows: weeks } = await db.query(
      `select w.number, w.start_date, w.planned_load, w.is_deload, ph.type as phase
         from plans.weeks w join plans.phases ph on ph.id = w.phase_id
        where w.plan_id = $1 and w.start_date <= $2 and w.start_date + 6 >= $2`,
      [plan.id, date],
    );
    const { rows: sessions } = await db.query(
      `select ${SESSION_COLUMNS} from plans.sessions s
        where s.plan_id = $1 and s.scheduled_on = $2 and s.status <> 'removed'
        order by s.created_at`,
      [plan.id, date],
    );
    const { rows: next } = await db.query(
      `select ${SESSION_COLUMNS} from plans.sessions s
        where s.plan_id = $1 and s.scheduled_on > $2 and s.status = 'planned' and s.type <> 'rest'
        order by s.scheduled_on, s.created_at limit 1`,
      [plan.id, date],
    );
    const blocks = await blocksFor(db, [...sessions, ...next].map((s) => s.id));
    const withBlocks = (s: Record<string, unknown>) => {
      const { week_id: _w, ...rest } = s;
      return { ...rest, blocks: (blocks.get(s.id) ?? []).map(({ session_id: _s, ...b }) => b) };
    };
    // Logs completed on this calendar date (UTC; the phone filters further if needed).
    const logs = await loadLogs(db, userId, "l.completed_at >= $2::date - 1 and l.completed_at < $2::date + 2", [date]);
    const sessionIds = new Set(sessions.map((s) => s.id));
    const feedback = await todayFeedback(db, userId, plan.id, date);
    const days_to_race = plan.race_date
      ? Math.round((Date.parse(plan.race_date) - Date.parse(date)) / 86_400_000)
      : null;

    return c.json({
      date,
      plan: { ...plan, days_to_race },
      week: weeks[0] ?? null,
      sessions: sessions.map(withBlocks),
      next_session: next[0] ? withBlocks(next[0]) : null,
      logs: logs.filter((l) => (l.session_id && sessionIds.has(l.session_id)) || !l.session_id),
      readiness: feedback.readiness,
      suggestion: feedback.suggestion,
    });
  });

  return app;
}
