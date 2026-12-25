import { Hono } from "hono";
import { tx, type Db } from "../db.js";
import { openRequest } from "../healthBox.js";
import { loadPlanTree } from "../planTree.js";

/**
 * "Download My Data": everything stored about the person, as one JSON
 * file. Other people appear only as the name and username the person
 * already sees in the app. Left out: push tokens and internal keys.
 */
export function exportRoutes(db: Db) {
  const app = new Hono();

  app.get("/me/export", async (c) => {
    const { userId } = c.get("caller");
    const data = await tx(db, async (q) => {
      await q.query("set transaction isolation level repeatable read, read only");
      const list = async (sql: string) => (await q.query(sql, [userId])).rows;
      /** Whole rows as JSON, without the columns named. */
      const rows = async (table: string, owner: string, drop: string[] = [], order = "1") =>
        (await list(`select to_jsonb(t) - array[${["user_id", ...drop].map((d) => `'${d}'`).join(", ")}]::text[] as row
                       from ${table} t where t.${owner} = $1 order by ${order}`)).map((r) => r.row);
      const people = (table: string, mine: string, theirs: string, extra: string) =>
        list(`select p.username, p.display_name, ${extra} from ${table} t
                left join profile.profiles p on p.user_id = t.${theirs} where t.${mine} = $1 order by t.created_at`);

      const photo = await list("select content_type, encode(image, 'base64') as data from profile.avatars where user_id = $1");
      const stored = await list("select id, request from plans.plans where user_id = $1 order by created_at");
      const plans = [];
      for (const p of stored) {
        plans.push({
          ...(await loadPlanTree(q, userId, p.id as string)),
          answers: p.request ? openRequest(p.request as Record<string, unknown>, userId) : null,
        });
      }
      return {
        exported_at: new Date().toISOString(),
        account: (await list("select id, is_guest, email, created_at from identity.users where id = $1"))[0],
        sign_in: await list("select provider, linked_at from identity.auth_identities where user_id = $1 order by linked_at"),
        profile: (await rows("profile.profiles", "user_id", ["photo_key"]))[0] ?? null,
        photo: photo[0] ?? null,
        consents: await rows("health.consents", "user_id", ["id"], "t.granted_at"),
        goals: await rows("plans.goals", "user_id", [], "t.created_at"),
        plans,
        workouts: await list(
          `select to_jsonb(l) - array['user_id', 'idempotency_key'] ||
                  jsonb_build_object('block_results', coalesce((select jsonb_agg(to_jsonb(r) - 'log_id' order by r.position)
                                                                  from training.block_results r where r.log_id = l.id), '[]')) as row
             from training.workout_logs l where l.user_id = $1 order by l.completed_at`,
        ).then((r) => r.map((x) => x.row)),
        health_summaries: await rows("metrics.daily_metrics", "user_id", [], "t.day"),
        recovery_and_load: await rows("metrics.athlete_state", "user_id", [], "t.day"),
        coach_suggestions: await rows("engine.suggestions", "user_id", [], "t.created_at"),
        notifications: await rows("notify.messages", "user_id", ["error"], "t.created_at"),
        following: await people("social.follows", "follower_id", "followee_id", "t.status, t.created_at"),
        followers: await people("social.follows", "followee_id", "follower_id", "t.status, t.created_at"),
        muted: await people("social.mutes", "user_id", "muted_id", "t.created_at"),
        blocked: await people("social.blocks", "blocker_id", "blocked_id", "t.created_at"),
        reports_sent: await people("social.reports", "reporter_id", "reported_id", "t.reason, t.details, t.created_at"),
        invites_sent: await people("social.train_invites", "host_id", "partner_id", "t.title, t.starts_at, t.place, t.note, t.status, t.created_at"),
        invites_received: await people("social.train_invites", "partner_id", "host_id", "t.title, t.starts_at, t.place, t.note, t.status, t.created_at"),
        reactions_given: await rows("social.reactions", "user_id", [], "t.created_at"),
      };
    });
    return c.json(data, 200, {
      "cache-control": "no-store",
      "content-disposition": 'attachment; filename="hyroxtrainer-data.json"',
    });
  });

  return app;
}
