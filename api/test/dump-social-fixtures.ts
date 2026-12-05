// One-off: writes real social API responses as iOS decoding fixtures.
//   scripts/with-test-db.sh npx --prefix api tsx api/test/dump-social-fixtures.ts ios/Packages/HyroxKit/Tests/HyroxCoreTests/Fixtures
import { randomUUID } from "node:crypto";
import { writeFileSync } from "node:fs";
import { SignJWT } from "jose";
import { createApp } from "../src/app.js";
import { supabaseVerifier } from "../src/auth.js";
import { createPool } from "../src/db.js";

const SECRET = "fixture-secret-fixture-secret-123456";
const db = createPool(process.env.DATABASE_URL!);
const app = createApp({ db, verify: supabaseVerifier({ jwtSecret: SECRET }) });
const out = process.argv[2]!;

async function member(name: string, tag: string) {
  const id = randomUUID();
  await db.query("insert into auth.users (id, is_anonymous) values ($1, true)", [id]);
  await db.query("update identity.users set is_guest = false where id = $1", [id]);
  await db.query("update profile.profiles set display_name = $2, username = $3 where user_id = $1", [id, name, tag]);
  const token = await new SignJWT({ role: "authenticated" }).setProtectedHeader({ alg: "HS256" }).setSubject(id)
    .setAudience("authenticated").setExpirationTime("1h").sign(new TextEncoder().encode(SECRET));
  const call = async (method: string, path: string, body?: unknown, extra: Record<string, string> = {}) => {
    const r = await app.request(path, { method, headers: { authorization: `Bearer ${token}`, "content-type": "application/json", ...extra }, body: body ? JSON.stringify(body) : undefined });
    return r.text();
  };
  return { id, call };
}

const me = await member("Alex Lee", "alex_lee");
const sam = await member("Sam Rivera", "sam_rivera");
await me.call("POST", `/v1/users/${sam.id}/follow`);
await sam.call("POST", `/v1/me/follow-requests/${me.id}/accept`);
await sam.call("POST", `/v1/users/${me.id}/follow`);
await me.call("POST", `/v1/me/follow-requests/${sam.id}/accept`);
await sam.call("POST", "/v1/logs", { completed_at: "2026-11-28T18:00:00.000Z", status: "completed", kind: "run", duration_minutes: 42, rpe: 7, distance_m: 8000 }, { "idempotency-key": "s1" });
const feed = JSON.parse(await me.call("GET", "/v1/feed"));
await me.call("PUT", `/v1/workouts/${feed.items[0].id}/reaction`, { emoji: "fire" });
await me.call("PUT", `/v1/users/${sam.id}/mute`);
await me.call("POST", "/v1/train-invites", { partner_id: sam.id, starts_at: new Date(Date.now() + 2 * 86400_000).toISOString(), place: "Gym on 5th", note: "Bring chalk" });

const pretty = (s: string) => JSON.stringify(JSON.parse(s), null, 1);
writeFileSync(`${out}/feed.json`, pretty(await me.call("GET", "/v1/feed")));
writeFileSync(`${out}/person.json`, pretty(await me.call("GET", `/v1/users/${sam.id}`)));
writeFileSync(`${out}/people.json`, pretty(await me.call("GET", "/v1/users/search?q=sam")));
writeFileSync(`${out}/invites.json`, pretty(await sam.call("GET", "/v1/train-invites")));
writeFileSync(`${out}/me.json`, pretty(await me.call("GET", "/v1/me")));
await db.end();
