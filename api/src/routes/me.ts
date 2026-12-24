import { Hono } from "hono";
import { z } from "zod";
import type { RevokeApple } from "../apple.js";
import { tx, type Db } from "../db.js";
import { ApiError, notFound } from "../errors.js";
import { uuidParam } from "./plans.js";

export function meRoutes(db: Db, revokeApple?: RevokeApple) {
  const app = new Hono();
  // apple_revocation: Delete Account can disconnect Sign in with Apple, so
  // the app asks Apple for a code first.
  const withOptions = (me: Record<string, unknown>) => ({ ...me, apple_revocation: revokeApple !== undefined });

  const profileQuery = `select u.id, u.is_guest, u.email, u.created_at, p.username, p.display_name, p.name_source,
            p.units, p.tier, p.division, p.active_plan_id, a.updated_at as photo_updated_at,
            p.is_private, p.privacy, p.avatar_seed, p.visibility_chosen_at is not null as visibility_chosen
       from identity.users u
       left join profile.profiles p on p.user_id = u.id
       left join profile.avatars a on a.user_id = u.id
      where u.id = $1`;

  app.get("/me", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query(profileQuery, [userId]);
    return c.json(withOptions(rows[0]));
  });

  // Edit the profile. Email is never editable (it comes from Apple or
  // Google), so a body that sends one is refused.
  const Shared = z.enum(["friends", "nobody"]);
  const ProfilePatch = z
    .object({
      username: z.string().trim().regex(/^[A-Za-z0-9_]{3,20}$/, "3 to 20 letters, numbers or _").nullable(),
      display_name: z.string().trim().min(1).max(50).nullable(),
      name_source: z.enum(["provider", "username", "device", "custom"]),
      units: z.enum(["imperial", "metric"]),
      // Seed of the drawn avatar; "Shuffle" in Edit Profile sends a new one.
      avatar_seed: z.number().int().min(0).max(2147483647),
      // Social: private accounts approve each follower; privacy says what
      // followers see ("friends" = followers).
      is_private: z.boolean(),
      privacy: z
        .object({
          goal: Shared,
          predicted_time: Shared,
          adherence: Shared,
          workouts: Shared,
          // Workouts imported from Apple Health; off unless turned on.
          imports: Shared,
        })
        .partial()
        .strict(),
    })
    .partial()
    .strict();
  const editable = ["username", "display_name", "name_source", "units", "is_private", "avatar_seed"] as const;

  app.patch("/me", async (c) => {
    const { userId } = c.get("caller");
    const raw = await c.req.json();
    if (raw && typeof raw === "object" && "email" in raw) {
      throw new ApiError(422, "email_immutable", "Email can't be changed");
    }
    const body = ProfilePatch.parse(raw);
    const fields = editable.filter((k) => body[k] !== undefined);
    const privacy = body.privacy && Object.keys(body.privacy).length ? body.privacy : undefined;
    if (fields.length || privacy) {
      const sets = [
        ...fields.map((k, i) => `${k} = $${i + 2}`),
        ...(privacy ? [`privacy = privacy || $${fields.length + 2}::jsonb`] : []),
        ...(body.is_private !== undefined ? ["visibility_chosen_at = coalesce(visibility_chosen_at, now())"] : []),
      ].join(", ");
      try {
        await db.query("insert into profile.profiles (user_id) values ($1) on conflict (user_id) do nothing", [userId]);
        await db.query(`update profile.profiles set ${sets} where user_id = $1`, [
          userId,
          ...fields.map((k) => body[k]),
          ...(privacy ? [JSON.stringify(privacy)] : []),
        ]);
      } catch (err) {
        if ((err as { code?: string }).code === "23505") {
          throw new ApiError(409, "username_taken", "That username is taken");
        }
        throw err;
      }
    }
    const { rows } = await db.query(profileQuery, [userId]);
    return c.json(withOptions(rows[0]));
  });

  // Account photo: a small square image the phone has already resized.
  const MAX_PHOTO_BYTES = 256 * 1024;
  const PhotoUpload = z.object({
    content_type: z.enum(["image/jpeg", "image/png"]),
    data: z.string().min(1).max(Math.ceil(MAX_PHOTO_BYTES / 3) * 4 + 4),
  });

  app.put("/me/photo", async (c) => {
    const { userId } = c.get("caller");
    const body = PhotoUpload.parse(await c.req.json());
    const image = Buffer.from(body.data, "base64");
    if (!image.length || image.length > MAX_PHOTO_BYTES) {
      throw new ApiError(422, "photo_too_large", "The photo must be under 256 KB");
    }
    const { rows } = await db.query(
      `insert into profile.avatars (user_id, image, content_type) values ($1, $2, $3)
       on conflict (user_id) do update
         set image = excluded.image, content_type = excluded.content_type, updated_at = now()
       returning updated_at`,
      [userId, image, body.content_type],
    );
    const updatedAt = rows[0].updated_at as Date;
    await db.query("update profile.profiles set photo_key = $2 where user_id = $1", [
      userId,
      `avatar:${updatedAt.getTime()}`,
    ]);
    return c.json({ photo_updated_at: updatedAt });
  });

  app.get("/me/photo", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query("select image, content_type from profile.avatars where user_id = $1", [userId]);
    if (!rows[0]) throw notFound("Photo");
    return c.body(new Uint8Array(rows[0].image as Buffer), 200, {
      "content-type": rows[0].content_type as string,
      "cache-control": "private, no-cache",
    });
  });

  app.delete("/me/photo", async (c) => {
    const { userId } = c.get("caller");
    await tx(db, async (q) => {
      await q.query("delete from profile.avatars where user_id = $1", [userId]);
      await q.query("update profile.profiles set photo_key = null where user_id = $1", [userId]);
    });
    return c.body(null, 204);
  });

  // Delete the account and all of its data now (App Store guideline
  // 5.1.1(v)). The old tokens stop working because the user is gone.
  app.delete("/me", async (c) => {
    const { userId } = c.get("caller");
    const { rows } = await db.query("select identity.delete_account($1) as deleted", [userId]);
    if (!rows[0]?.deleted) throw notFound("Account");
    return c.body(null, 204);
  });

  // Before Delete Account: end the app's Sign in with Apple connection. A
  // problem at Apple never stands in the way of deleting the account.
  const AppleCode = z.object({ authorization_code: z.string().min(1).max(2000) }).strict();
  app.post("/me/revoke-apple", async (c) => {
    const { userId } = c.get("caller");
    const { authorization_code } = AppleCode.parse(await c.req.json());
    if (!revokeApple) return c.json({ revoked: false });
    const { rows } = await db.query(
      "select provider_subject from identity.auth_identities where user_id = $1 and provider = 'apple'",
      [userId],
    );
    try {
      return c.json({ revoked: await revokeApple(authorization_code, rows.map((r) => r.provider_subject as string)) });
    } catch (err) {
      console.error(`Sign in with Apple revocation failed: ${(err as Error).message}`);
      return c.json({ revoked: false });
    }
  });

  // The phone is switching from this guest to an existing account. The
  // guest is deleted after 30 days unless it is used again.
  app.post("/me/leave-guest", async (c) => {
    const { userId } = c.get("caller");
    await db.query("update identity.users set left_at = now() where id = $1 and is_guest", [userId]);
    return c.body(null, 204);
  });

  // Consents (health data, AI processing, friend sharing, and health_sync
  // for the daily health summary upload). One live grant
  // per scope; revoking keeps the row for the record.
  const Scope = z.enum(["health_data", "ai_processing", "friend_sharing", "health_sync"]);
  const Grant = z.object({ scope: Scope, policy_version: z.string().trim().min(1).max(64) });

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
    const rows = await tx(db, async (q) => {
      // Agreeing to new terms replaces the agreement to the old ones.
      await q.query(
        `update health.consents set revoked_at = now()
          where user_id = $1 and scope = $2 and revoked_at is null and policy_version <> $3`,
        [userId, body.scope, body.policy_version],
      );
      const granted = await q.query(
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
      return granted.rows;
    });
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
        // The same readings, copied as evidence for a suggestion.
        const readings = "array['hrv_vs_baseline_pct', 'rhr_vs_baseline_bpm', 'sleep_minutes']";
        await q.query(`update engine.suggestions set evidence = evidence - ${readings} where user_id = $1`, [userId]);
        await q.query(
          `update ops.outbox set payload = jsonb_set(payload, '{evidence}', (payload -> 'evidence') - ${readings})
            where payload ->> 'user_id' = $1 and jsonb_typeof(payload -> 'evidence') = 'object'`,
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
