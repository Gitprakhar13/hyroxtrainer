import { Hono, type Context } from "hono";
import { z } from "zod";
import { tx, type Db, type Tx } from "../db.js";
import { ApiError, notFound } from "../errors.js";
import { uuidParam } from "./plans.js";

/**
 * Social (plan doc "Social: follow, feed and train together"): find people
 * by name or @username, follow them (profiles are public by default;
 * private accounts approve each follower), a feed of finished workouts
 * with emoji reactions (formerly kudos), a push to followers when someone
 * finishes a workout (mutable per person), blocking and reports, and
 * inviting a training partner (a mutual follow) to a session.
 *
 * What another person can see is decided in SQL by social.can_see(). A feed
 * item or push never carries heart rate, effort, pain flags or notes.
 */

/** The reactions people can pick, as stored, and the emoji the app draws. */
export const REACTIONS = { fire: "🔥", muscle: "💪", clap: "👏", heart: "❤️", party: "🎉", wow: "😮" } as const;
type Reaction = keyof typeof REACTIONS;
/** Older app builds give kudos; they count as this reaction. */
const KUDOS_REACTION: Reaction = "clap";

/** A workout logged this long after it happened sends no push. */
const WORKOUT_PUSH_MAX_AGE_HOURS = 12;
/** Workout pushes one follower gets from one person in 24 hours. */
const WORKOUT_PUSHES_PER_DAY = 2;

type Q = Db | Tx;

/** Guests can't take part until they sign up (spec ACC-5). */
function member(c: Context): string {
  const { userId, isGuest } = c.get("caller");
  if (isGuest) throw new ApiError(403, "sign_up_required", "Sign up to find and follow people");
  return userId;
}

/** A person as another person sees them: card fields and how they relate. */
const personColumns = `u.id, p.username, p.display_name, p.is_private, a.updated_at as photo_updated_at, p.avatar_seed,
       coalesce(fo.status, 'none') as following, coalesce(fb.status, 'none') as follows_me,
       exists (select 1 from social.mutes m where m.user_id = $1 and m.muted_id = u.id) as muted`;
const personJoins = `join profile.profiles p on p.user_id = u.id
       left join profile.avatars a on a.user_id = u.id
       left join social.follows fo on fo.follower_id = $1 and fo.followee_id = u.id
       left join social.follows fb on fb.follower_id = u.id and fb.followee_id = $1`;
/** Signed up, not deleted, and no block either way. */
const reachable = `not u.is_guest and u.deleted_at is null and not social.blocked($1, u.id)`;

async function person(q: Q, viewer: string, id: string) {
  const { rows } = await q.query(
    `select ${personColumns} from identity.users u ${personJoins} where u.id = $2 and ${reachable}`,
    [viewer, id],
  );
  if (!rows[0]) throw notFound("Person");
  return rows[0];
}

async function people(q: Q, viewer: string, where: string, params: unknown[] = [], order = "p.display_name, p.username") {
  const { rows } = await q.query(
    `select ${personColumns} from identity.users u ${personJoins} where ${reachable} and (${where}) order by ${order} limit 200`,
    [viewer, ...params],
  );
  return rows;
}

async function nameOf(q: Q, id: string): Promise<string> {
  const { rows } = await q.query(
    `select coalesce(display_name, '@' || username::text, 'Someone') as name from profile.profiles where user_id = $1`,
    [id],
  );
  return (rows[0]?.name as string | undefined) ?? "Someone";
}

/** Queue a push for `to`, outside their quiet hours. Each ref goes once. */
async function push(q: Q, to: string, ref: string, title: string, body: string, data: Record<string, string>) {
  await q.query(
    `insert into notify.messages (user_id, kind, ref, title, body, data, send_after)
     select $1, 'social', $2, $3, $4, $5::jsonb, notify.social_send_after($1)
      where exists (select 1 from notify.devices where user_id = $1)
     on conflict (user_id, kind, ref) do nothing`,
    [to, ref.slice(0, 80), title.slice(0, 80), body.slice(0, 240), JSON.stringify(data)],
  );
}

/**
 * How people reacted to a workout: the total and whether the viewer did
 * (kudos_count and kudos_by_me, kept for older app builds), the count per
 * emoji (most first) and the viewer's own.
 */
function reactionColumns(log: string, viewer: string) {
  return `(select count(*)::int from social.reactions r where r.log_id = ${log}) as kudos_count,
         exists (select 1 from social.reactions r where r.log_id = ${log} and r.user_id = ${viewer}) as kudos_by_me,
         coalesce((select json_agg(json_build_object('emoji', x.emoji, 'count', x.n) order by x.n desc, x.emoji)
                     from (select r.emoji, count(*)::int as n from social.reactions r
                            where r.log_id = ${log} group by r.emoji) x), '[]'::json) as reactions,
         (select r.emoji from social.reactions r where r.log_id = ${log} and r.user_id = ${viewer}) as my_reaction`;
}

/**
 * Tell the people who follow `author` that they finished a workout: one
 * push per follower who may see their workouts, hasn't muted them, isn't
 * blocked either way and has a phone. Only for workouts finished in the
 * last 12 hours, and at most two a day per follower from one person. The
 * push says what and how long, never heart rate, effort, pain or notes.
 * Workouts imported from Apple Health send none unless the person shares them.
 */
export async function notifyFollowersOfWorkout(q: Q, author: string, logId: string) {
  const name = await nameOf(q, author);
  await q.query(
    `with log as (
       select l.id, l.duration_minutes, l.distance_m,
              coalesce(nullif(s.title, ''), case l.kind when 'run' then 'Run' when 'strength' then 'Strength session'
                when 'stations' then 'Station session' when 'recovery' then 'Recovery session' else 'Workout' end) as title
         from training.workout_logs l
         join identity.users u on u.id = l.user_id
         join profile.profiles p on p.user_id = l.user_id
         left join plans.sessions s on s.id = l.session_id
        where social.shares_log(l.source, l.shared, p.privacy) and l.id = $2 and l.user_id = $1 and l.status in ('completed', 'partial') and l.kind <> 'rest'
          and not u.is_guest and u.deleted_at is null
          and l.completed_at > now() - make_interval(hours => $4)
     ), fans as (
       select f.follower_id as id, coalesce(p.units, 'imperial') as units
         from social.follows f
         join identity.users fu on fu.id = f.follower_id and fu.deleted_at is null
         left join profile.profiles p on p.user_id = f.follower_id
        where f.followee_id = $1 and f.status = 'accepted'
          and social.can_see(f.follower_id, $1, 'workouts')
          and not exists (select 1 from social.mutes m where m.user_id = f.follower_id and m.muted_id = $1)
          and exists (select 1 from notify.devices d where d.user_id = f.follower_id)
          and (select count(*) from notify.messages n
                where n.user_id = f.follower_id and n.kind = 'social' and n.ref like 'workout:%'
                  and n.data ->> 'user_id' = $1::text and n.created_at > now() - interval '24 hours') < $5
     )
     insert into notify.messages (user_id, kind, ref, title, body, data, send_after)
     select fans.id, 'social', 'workout:' || log.id,
            left($3 || ' finished a workout', 80),
            left(concat_ws(' · ', log.title,
                   case when log.duration_minutes > 0 then log.duration_minutes || ' min' end,
                   case when log.distance_m > 0 then
                     case when fans.units = 'metric' then to_char(log.distance_m / 1000.0, 'FM990.0') || ' km'
                          else to_char(log.distance_m / 1609.344, 'FM990.0') || ' mi' end end), 240),
            jsonb_build_object('screen', 'feed', 'log_id', log.id, 'user_id', $1::text),
            notify.social_send_after(fans.id)
       from log cross join fans
     on conflict (user_id, kind, ref) do nothing`,
    [author, logId, name, WORKOUT_PUSH_MAX_AGE_HOURS, WORKOUT_PUSHES_PER_DAY],
  );
}

/** Feed items: finished workouts the viewer may see. $1 = viewer. */
const feedSelect = `
  with visible as (
    select $1::uuid as uid
    union
    select f.followee_id from social.follows f
      join profile.profiles p on p.user_id = f.followee_id
      join identity.users u on u.id = f.followee_id
     where f.follower_id = $1 and f.status = 'accepted' and u.deleted_at is null
       and coalesce(p.privacy ->> 'workouts', 'friends') <> 'nobody'
       and not social.blocked($1, f.followee_id)
  )
  select l.id, l.user_id, l.completed_at, l.kind, l.status, l.duration_minutes, l.distance_m,
         s.title as session_title, s.type as session_type,
         ${reactionColumns("l.id", "$1")}
    from training.workout_logs l
    join visible v on v.uid = l.user_id
    left join profile.profiles lp on lp.user_id = l.user_id
    left join plans.sessions s on s.id = l.session_id
   where (l.user_id = $1 or social.shares_log(l.source, l.shared, lp.privacy)) and l.status in ('completed', 'partial') and l.kind <> 'rest'`;

async function withAuthors(q: Q, viewer: string, items: Record<string, unknown>[]) {
  const ids = [...new Set(items.map((i) => i.user_id as string))];
  const authors = ids.length ? await people(q, viewer, "u.id = any($2::uuid[]) or u.id = $1", [ids]) : [];
  const byId = new Map(authors.map((a) => [a.id as string, a]));
  return items
    .filter((i) => byId.has(i.user_id as string))
    .map(({ user_id, ...rest }) => ({ ...rest, user: byId.get(user_id as string) }));
}

const Report = z
  .object({
    reason: z.enum(["spam", "harassment", "inappropriate", "impersonation", "other"]),
    details: z.string().trim().max(500).optional(),
  })
  .strict();

const NewInvite = z
  .object({
    partner_id: z.uuid(),
    starts_at: z.iso.datetime({ offset: true }),
    session_id: z.uuid().optional(),
    title: z.string().trim().min(1).max(60).optional(),
    place: z.string().trim().min(1).max(80).optional(),
    note: z.string().trim().min(1).max(200).optional(),
  })
  .strict();

const inviteSelect = `select i.id, i.host_id, i.partner_id, i.title, i.starts_at, i.place, i.note, i.status,
         i.session_id, s.type as session_type, s.target_minutes as session_minutes, i.created_at
    from social.train_invites i left join plans.sessions s on s.id = i.session_id`;

async function inviteFor(q: Q, viewer: string, row: Record<string, unknown>) {
  const role = row.host_id === viewer ? "host" : "partner";
  const otherId = (role === "host" ? row.partner_id : row.host_id) as string;
  const { host_id, partner_id, ...rest } = row;
  const { rows } = await q.query(`select ${personColumns} from identity.users u ${personJoins} where u.id = $2`, [
    viewer,
    otherId,
  ]);
  return { ...rest, role, with: rows[0] ?? null };
}

export function socialRoutes(db: Db) {
  const app = new Hono();

  // --- Finding people ------------------------------------------------------

  app.get("/users/search", async (c) => {
    const viewer = member(c);
    const q = (c.req.query("q") ?? "").trim().replace(/^@/, "").toLowerCase();
    if (q.length < 2 || q.length > 50) {
      throw new ApiError(400, "invalid_request", "Search with 2 to 50 characters");
    }
    const like = q.replace(/[\\%_]/g, (ch) => `\\${ch}`);
    const { rows } = await db.query(
      `select ${personColumns} from identity.users u ${personJoins}
        where ${reachable} and u.id <> $1
          and (p.username is not null or p.display_name is not null)
          and (lower(p.username::text) like $2 || '%'
               or lower(p.display_name) like $2 || '%'
               or lower(p.display_name) like '% ' || $2 || '%')
        order by (lower(p.username::text) = $2) desc, (fo.status is not null) desc,
                 p.display_name nulls last, p.username
        limit 20`,
      [viewer, like],
    );
    return c.json({ people: rows });
  });

  // Someone's profile, with as much as their privacy settings allow.
  app.get("/users/:id", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    const base = await person(db, viewer, id);
    const { rows: counts } = await db.query(
      `select (select count(*)::int from social.follows where followee_id = $1 and status = 'accepted') as followers,
              (select count(*)::int from social.follows where follower_id = $1 and status = 'accepted') as following`,
      [id],
    );
    const { rows: see } = await db.query(
      `select social.can_see($1, $2, 'goal') as goal, social.can_see($1, $2, 'adherence') as adherence,
              social.can_see($1, $2, 'workouts') as workouts, social.partners($1, $2) as partners`,
      [viewer, id],
    );
    const can = see[0] as { goal: boolean; adherence: boolean; workouts: boolean; partners: boolean };
    let goal = null;
    if (can.goal) {
      const { rows } = await db.query(
        `select g.type, g.target_seconds, g.race_date, g.format, g.division, pl.name as plan_name
           from profile.profiles p join plans.plans pl on pl.id = p.active_plan_id
           join plans.goals g on g.id = pl.goal_id where p.user_id = $1`,
        [id],
      );
      goal = rows[0] ?? null;
    }
    let week = null;
    if (can.adherence) {
      // This Monday-to-Sunday week of the active plan: training sessions
      // planned, and how many of them have a finished log.
      const { rows } = await db.query(
        `select count(*)::int as planned,
                count(*) filter (where exists (
                  select 1 from training.workout_logs l
                   where l.session_id = s.id and l.status in ('completed', 'partial')))::int as done
           from profile.profiles p join plans.sessions s on s.plan_id = p.active_plan_id
          where p.user_id = $1 and s.type <> 'rest' and s.status = 'planned'
            and s.scheduled_on between date_trunc('week', current_date)::date
                                   and date_trunc('week', current_date)::date + 6`,
        [id],
      );
      week = rows[0]!.planned ? rows[0] : null;
    }
    let workouts = null;
    if (can.workouts) {
      const { rows } = await db.query(`${feedSelect} and l.user_id = $2 order by l.completed_at desc limit 10`, [
        viewer,
        id,
      ]);
      workouts = await withAuthors(db, viewer, rows);
    }
    return c.json({
      ...base,
      followers_count: counts[0]!.followers,
      following_count: counts[0]!.following,
      can_train_together: can.partners,
      goal,
      week,
      workouts,
      // false when their privacy (or not following them yet) hides it.
      visible: { goal: can.goal, adherence: can.adherence, workouts: can.workouts },
    });
  });

  // Their photo, for anyone who can find them.
  app.get("/users/:id/photo", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    const { rows } = await db.query(
      `select a.image, a.content_type from profile.avatars a join identity.users u on u.id = a.user_id
        where a.user_id = $2 and (u.id = $1 or (${reachable}))`,
      [viewer, id],
    );
    if (!rows[0]) throw notFound("Photo");
    return c.body(new Uint8Array(rows[0].image as Buffer), 200, {
      "content-type": rows[0].content_type as string,
      "cache-control": "private, max-age=300",
    });
  });

  // --- Following -----------------------------------------------------------

  app.post("/users/:id/follow", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    if (id === viewer) throw new ApiError(422, "invalid_request", "You can't follow yourself");
    return c.json(
      await tx(db, async (q) => {
        const target = await person(q, viewer, id);
        const status = target.is_private ? "pending" : "accepted";
        const { rowCount } = await q.query(
          `insert into social.follows (follower_id, followee_id, status, accepted_at)
           values ($1, $2, $3, case when $3 = 'accepted' then now() end)
           on conflict do nothing`,
          [viewer, id, status],
        );
        if (rowCount) {
          const name = await nameOf(q, viewer);
          if (status === "pending") {
            await push(q, id, `follow:${viewer}`, "New follow request", `${name} wants to follow you`, {
              screen: "requests",
              user_id: viewer,
            });
          } else {
            await push(q, id, `follow:${viewer}`, "New follower", `${name} started following you`, {
              screen: "profile",
              user_id: viewer,
            });
          }
        }
        return person(q, viewer, id);
      }),
    );
  });

  // Unfollow, or take back a request.
  app.delete("/users/:id/follow", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    await db.query("delete from social.follows where follower_id = $1 and followee_id = $2", [viewer, id]);
    return c.body(null, 204);
  });

  app.get("/me/follow-requests", async (c) => {
    const viewer = member(c);
    const rows = await people(
      db,
      viewer,
      "fb.status = 'pending'",
      [],
      "(select created_at from social.follows where follower_id = u.id and followee_id = $1) desc",
    );
    return c.json({ people: rows });
  });

  app.post("/me/follow-requests/:id/accept", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    return c.json(
      await tx(db, async (q) => {
        const { rowCount } = await q.query(
          `update social.follows set status = 'accepted', accepted_at = now()
            where follower_id = $1 and followee_id = $2 and status = 'pending'`,
          [id, viewer],
        );
        if (!rowCount) throw notFound("Follow request");
        const name = await nameOf(q, viewer);
        await push(q, id, `accepted:${viewer}`, "Request accepted", `${name} accepted your follow request`, {
          screen: "profile",
          user_id: viewer,
        });
        return person(q, viewer, id);
      }),
    );
  });

  app.post("/me/follow-requests/:id/decline", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    await db.query("delete from social.follows where follower_id = $1 and followee_id = $2 and status = 'pending'", [
      id,
      viewer,
    ]);
    return c.body(null, 204);
  });

  app.get("/me/followers", async (c) => {
    const viewer = member(c);
    return c.json({ people: await people(db, viewer, "fb.status = 'accepted'") });
  });

  app.get("/me/following", async (c) => {
    const viewer = member(c);
    return c.json({ people: await people(db, viewer, "fo.status = 'accepted'") });
  });

  // Remove someone who follows you.
  app.delete("/me/followers/:id", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    await db.query("delete from social.follows where follower_id = $1 and followee_id = $2", [id, viewer]);
    return c.body(null, 204);
  });

  // Mute or unmute someone's workout pushes. Their workouts still show in
  // the feed, and they aren't told.
  for (const [method, sql] of [
    ["put", "insert into social.mutes (user_id, muted_id) values ($1, $2) on conflict do nothing"],
    ["delete", "delete from social.mutes where user_id = $1 and muted_id = $2"],
  ] as const) {
    app[method]("/users/:id/mute", async (c) => {
      const viewer = member(c);
      const id = uuidParam(c.req.param("id"));
      if (id === viewer) throw new ApiError(422, "invalid_request", "You can't mute yourself");
      return c.json(
        await tx(db, async (q) => {
          const target = await person(q, viewer, id);
          await q.query(sql, [viewer, id]);
          return { ...target, muted: method === "put" };
        }),
      );
    });
  }

  // People you can train with: you follow each other.
  app.get("/me/partners", async (c) => {
    const viewer = member(c);
    return c.json({ people: await people(db, viewer, "fo.status = 'accepted' and fb.status = 'accepted'") });
  });

  // --- Blocking and reports --------------------------------------------------

  app.post("/users/:id/block", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    if (id === viewer) throw new ApiError(422, "invalid_request", "You can't block yourself");
    await tx(db, async (q) => {
      const { rows } = await q.query("select 1 from identity.users where id = $1 and deleted_at is null", [id]);
      if (!rows[0]) throw notFound("Person");
      await q.query("insert into social.blocks (blocker_id, blocked_id) values ($1, $2) on conflict do nothing", [
        viewer,
        id,
      ]);
      await q.query(
        `delete from social.follows
          where (follower_id = $1 and followee_id = $2) or (follower_id = $2 and followee_id = $1)`,
        [viewer, id],
      );
      await q.query(
        `update social.train_invites set status = 'cancelled'
          where status in ('pending', 'accepted')
            and ((host_id = $1 and partner_id = $2) or (host_id = $2 and partner_id = $1))`,
        [viewer, id],
      );
    });
    return c.body(null, 204);
  });

  app.delete("/users/:id/block", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    await db.query("delete from social.blocks where blocker_id = $1 and blocked_id = $2", [viewer, id]);
    return c.body(null, 204);
  });

  // Who you blocked, so you can unblock them (they are hidden everywhere else).
  app.get("/me/blocks", async (c) => {
    const viewer = member(c);
    const { rows } = await db.query(
      `select u.id, p.username, p.display_name, a.updated_at as photo_updated_at, p.avatar_seed
         from social.blocks b join identity.users u on u.id = b.blocked_id
         join profile.profiles p on p.user_id = u.id
         left join profile.avatars a on a.user_id = u.id
        where b.blocker_id = $1 and u.deleted_at is null order by b.created_at desc`,
      [viewer],
    );
    return c.json({ people: rows });
  });

  app.post("/users/:id/report", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    if (id === viewer) throw new ApiError(422, "invalid_request", "You can't report yourself");
    const body = Report.parse(await c.req.json());
    const { rows } = await db.query("select 1 from identity.users where id = $1", [id]);
    if (!rows[0]) throw notFound("Person");
    await db.query("insert into social.reports (reporter_id, reported_id, reason, details) values ($1, $2, $3, $4)", [
      viewer,
      id,
      body.reason,
      body.details || null,
    ]);
    return c.body(null, 201);
  });

  // --- Feed and kudos --------------------------------------------------------

  // Finished workouts by you and the people you follow, newest first.
  // Page with ?before=<completed_at of the last item>.
  app.get("/feed", async (c) => {
    const viewer = member(c);
    const limit = Math.min(Math.max(Number(c.req.query("limit") ?? 20) || 20, 1), 50);
    const before = c.req.query("before");
    if (before !== undefined && !z.iso.datetime({ offset: true }).safeParse(before).success) {
      throw new ApiError(400, "invalid_request", "before must be an ISO date-time");
    }
    const { rows } = await db.query(
      `${feedSelect} and ($2::timestamptz is null or l.completed_at < $2) order by l.completed_at desc limit $3`,
      [viewer, before ?? null, limit],
    );
    const items = await withAuthors(db, viewer, rows);
    const last = rows.at(-1)?.completed_at as Date | undefined;
    return c.json({ items, next_before: rows.length === limit && last ? last.toISOString() : null });
  });

  async function visibleLog(q: Q, viewer: string, logId: string) {
    const { rows } = await q.query(`${feedSelect} and l.id = $2`, [viewer, logId]);
    if (!rows[0]) throw notFound("Workout");
    return rows[0] as { id: string; user_id: string; session_title: string | null; kind: string };
  }

  async function reactionState(q: Q, viewer: string, logId: string) {
    const { rows } = await q.query(`select ${reactionColumns("$1::uuid", "$2::uuid")}`, [logId, viewer]);
    return rows[0];
  }

  /** Kudos state, as older app builds read it. */
  async function kudosState(q: Q, viewer: string, logId: string) {
    const { kudos_count, kudos_by_me } = await reactionState(q, viewer, logId);
    return { kudos_count, kudos_by_me };
  }

  /**
   * Set the viewer's reaction on someone else's workout. The owner gets one
   * push the first time a person reacts; changing the emoji sends no more.
   */
  async function react(q: Q, viewer: string, logId: string, emoji: Reaction, keep = false) {
    const log = await visibleLog(q, viewer, logId);
    if (log.user_id === viewer) throw new ApiError(422, "invalid_request", "React to other people's workouts");
    const { rows } = await q.query(
      `insert into social.reactions (log_id, user_id, emoji) values ($1, $2, $3)
       on conflict (log_id, user_id) do update set emoji = case when $4 then social.reactions.emoji else excluded.emoji end
       returning (xmax = 0) as added`,
      [logId, viewer, emoji, keep],
    );
    if (rows[0]?.added) {
      const name = await nameOf(q, viewer);
      const what = log.session_title ?? "workout";
      await push(q, log.user_id, `kudos:${logId}:${viewer}`, `${name} reacted ${REACTIONS[emoji]}`,
        `${name} reacted ${REACTIONS[emoji]} to your ${what}`, { screen: "feed", log_id: logId });
    }
  }

  const NewReaction = z
    .object({ emoji: z.enum(Object.keys(REACTIONS) as [Reaction, ...Reaction[]]) })
    .strict();

  app.put("/workouts/:id/reaction", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    const { emoji } = NewReaction.parse(await c.req.json());
    return c.json(
      await tx(db, async (q) => {
        await react(q, viewer, id, emoji);
        return reactionState(q, viewer, id);
      }),
    );
  });

  app.delete("/workouts/:id/reaction", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    await db.query("delete from social.reactions where log_id = $1 and user_id = $2", [id, viewer]);
    return c.json(await reactionState(db, viewer, id));
  });

  // Kudos, for app builds from before reactions: a clap, unless they
  // already reacted.
  app.post("/workouts/:id/kudos", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    return c.json(
      await tx(db, async (q) => {
        await react(q, viewer, id, KUDOS_REACTION, true);
        return kudosState(q, viewer, id);
      }),
    );
  });

  app.delete("/workouts/:id/kudos", async (c) => {
    const viewer = member(c);
    const id = uuidParam(c.req.param("id"));
    await db.query("delete from social.reactions where log_id = $1 and user_id = $2", [id, viewer]);
    return c.json(await kudosState(db, viewer, id));
  });

  // --- Train together ----------------------------------------------------------

  app.post("/train-invites", async (c) => {
    const viewer = member(c);
    const body = NewInvite.parse(await c.req.json());
    const startsAt = new Date(body.starts_at);
    const now = Date.now();
    if (startsAt.getTime() < now - 60 * 60 * 1000 || startsAt.getTime() > now + 120 * 24 * 60 * 60 * 1000) {
      throw new ApiError(422, "invalid_request", "Pick a time in the next 120 days");
    }
    const created = await tx(db, async (q) => {
      const { rows: ok } = await q.query("select social.partners($1, $2) as ok", [viewer, body.partner_id]);
      if (!ok[0]?.ok) {
        throw new ApiError(403, "not_partners", "You can invite people you follow who follow you back");
      }
      let title = body.title;
      if (body.session_id) {
        const { rows } = await q.query(
          `select s.title from plans.sessions s join plans.plans p on p.id = s.plan_id
            where s.id = $1 and p.user_id = $2`,
          [body.session_id, viewer],
        );
        if (!rows[0]) throw notFound("Session");
        title ??= rows[0].title as string;
      }
      const { rows } = await q.query(
        `insert into social.train_invites (host_id, partner_id, session_id, title, starts_at, place, note)
         values ($1, $2, $3, $4, $5, $6, $7) returning id`,
        [viewer, body.partner_id, body.session_id ?? null, (title ?? "Train together").slice(0, 60), startsAt,
          body.place ?? null, body.note ?? null],
      );
      const inviteId = rows[0].id as string;
      const name = await nameOf(q, viewer);
      await push(q, body.partner_id, `invite:${inviteId}`, "Train together?", `${name} invited you to ${title ?? "train together"}`, {
        screen: "invite",
        invite_id: inviteId,
      });
      const { rows: out } = await q.query(`${inviteSelect} where i.id = $1`, [inviteId]);
      return inviteFor(q, viewer, out[0]);
    });
    return c.json(created, 201);
  });

  // Upcoming invites you sent or got (from 12 hours ago on), soonest first.
  app.get("/train-invites", async (c) => {
    const viewer = member(c);
    const { rows } = await db.query(
      `${inviteSelect}
        where (i.host_id = $1 or i.partner_id = $1) and i.status in ('pending', 'accepted')
          and i.starts_at >= now() - interval '12 hours'
          and not social.blocked(i.host_id, i.partner_id)
        order by i.starts_at limit 50`,
      [viewer],
    );
    return c.json({ invites: await Promise.all(rows.map((r) => inviteFor(db, viewer, r))) });
  });

  const answer = (action: "accept" | "decline" | "cancel") =>
    app.post(`/train-invites/:id/${action}`, async (c) => {
      const viewer = member(c);
      const id = uuidParam(c.req.param("id"));
      return c.json(
        await tx(db, async (q) => {
          const { rows } = await q.query(
            "select * from social.train_invites where id = $1 and (host_id = $2 or partner_id = $2) for update",
            [id, viewer],
          );
          const inv = rows[0];
          if (!inv) throw notFound("Invite");
          const isPartner = inv.partner_id === viewer;
          const allowed =
            action === "cancel"
              ? ["pending", "accepted"].includes(inv.status)
              : isPartner && inv.status === "pending";
          if (!allowed) throw new ApiError(409, "invite_closed", "This invite can't be changed any more");
          const status = { accept: "accepted", decline: "declined", cancel: "cancelled" }[action];
          await q.query("update social.train_invites set status = $2 where id = $1", [id, status]);
          const other = isPartner ? inv.host_id : inv.partner_id;
          const name = await nameOf(q, viewer);
          const words = {
            accept: [`${name} is in`, `${name} will train with you: ${inv.title}`],
            decline: ["Invite declined", `${name} can't make ${inv.title}`],
            cancel: ["Session called off", `${name} called off ${inv.title}`],
          }[action];
          await push(q, other, `invite:${id}:${status}`, words[0]!, words[1]!, { screen: "invite", invite_id: id });
          const { rows: out } = await q.query(`${inviteSelect} where i.id = $1`, [id]);
          return inviteFor(q, viewer, out[0]);
        }),
      );
    });
  answer("accept");
  answer("decline");
  answer("cancel");

  return app;
}
