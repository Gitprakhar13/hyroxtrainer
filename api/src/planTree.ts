import type { Db, Tx } from "./db.js";
import { notFound } from "./errors.js";

type Q = Db | Tx;

export const PLAN_COLUMNS = `p.id, p.name, p.tier, p.status, p.start_date, p.end_date, p.current_version,
  p.generator, p.rules_version, p.model_version, p.goal_id, p.created_at, p.updated_at`;

export const BLOCK_COLUMNS = `b.id, b.session_id, b.position, b.exercise_id, b.label, b.sets, b.reps,
  b.distance_m, b.duration_s, b.load_kg, b.target_pace_s_km, b.target_rpe, b.notes`;

export const SESSION_COLUMNS = `s.id, s.week_id, s.scheduled_on, s.type, s.kind, s.title, s.target_minutes,
  s.target_rpe, s.is_key, s.source, s.status, s.skip_reason, s.rationale`;

/** The caller's plan row, or 404 (never reveals other people's plans). */
export async function ownPlan(q: Q, userId: string, planId: string, lock = false) {
  const { rows } = await q.query(
    `select ${PLAN_COLUMNS} from plans.plans p where p.id = $1 and p.user_id = $2 ${lock ? "for update" : ""}`,
    [planId, userId],
  );
  if (!rows[0]) throw notFound("Plan");
  return rows[0];
}

export function groupBy<T extends Record<string, unknown>>(rows: T[], key: keyof T) {
  const out = new Map<unknown, T[]>();
  for (const r of rows) {
    const k = r[key];
    out.set(k, [...(out.get(k) ?? []), r]);
  }
  return out;
}

/** Blocks for a set of sessions, keyed by session id, in order. */
export async function blocksFor(q: Q, sessionIds: string[]) {
  if (!sessionIds.length) return new Map<unknown, Record<string, unknown>[]>();
  const { rows } = await q.query(
    `select ${BLOCK_COLUMNS} from plans.blocks b where b.session_id = any($1) order by b.session_id, b.position`,
    [sessionIds],
  );
  return groupBy(rows, "session_id");
}

/** Plan -> goal, targets, phases -> weeks -> sessions -> blocks. */
export async function loadPlanTree(q: Q, userId: string, planId: string) {
  const plan = await ownPlan(q, userId, planId);
  // Sequential: q may be a single transaction client.
  const goal = await q.query(
    `select id, race_id, team_id, race_date, format, division, weight_class, type, target_seconds
       from plans.goals where id = $1`,
    [plan.goal_id],
  );
  const targets = await q.query(
    `select run_seconds, station_seconds, roxzone_seconds, split_source, model_version
       from plans.segment_targets where goal_id = $1`,
    [plan.goal_id],
  );
  const phases = await q.query(
    `select id, position, type, first_week, last_week, focus from plans.phases
      where plan_id = $1 order by position`,
    [planId],
  );
  const weeks = await q.query(
    `select id, phase_id, number, start_date, planned_load, is_deload from plans.weeks
      where plan_id = $1 order by number`,
    [planId],
  );
  const sessions = await q.query(
    `select ${SESSION_COLUMNS} from plans.sessions s
      where s.plan_id = $1 and s.status <> 'removed' order by s.scheduled_on, s.created_at`,
    [planId],
  );
  // The latest prediction (a 5 km time added later) wins over the one the
  // plan was built with.
  const prediction = await q.query(
    `select coalesce(p.prediction, v.snapshot->'prediction') as prediction,
            p.request->'benchmarks' as benchmarks
       from plans.plans p
       left join plans.plan_versions v on v.plan_id = p.id and v.version = 1
      where p.id = $1`,
    [planId],
  );
  const blocks = await blocksFor(q, sessions.rows.map((s) => s.id));
  const sessionsByWeek = groupBy(
    sessions.rows.map((s) => ({ ...s, blocks: strip(blocks.get(s.id) ?? [], "session_id") })),
    "week_id",
  );
  const weeksByPhase = groupBy(
    weeks.rows.map((w) => ({ ...w, sessions: strip(sessionsByWeek.get(w.id) ?? [], "week_id") })),
    "phase_id",
  );
  const { goal_id: _g, ...rest } = plan;
  return {
    ...rest,
    goal: goal.rows[0] ?? null,
    targets: targets.rows[0] ?? null,
    prediction: prediction.rows[0]?.prediction ?? null,
    benchmarks: prediction.rows[0]?.benchmarks ?? null,
    phases: phases.rows.map((p) => ({ ...p, weeks: strip(weeksByPhase.get(p.id) ?? [], "phase_id") })),
  };
}

function strip<T extends Record<string, unknown>>(rows: T[], key: string) {
  return rows.map((r) => {
    const { [key]: _drop, ...rest } = r;
    return rest;
  });
}
