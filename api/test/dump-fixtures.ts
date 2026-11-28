// One-off: writes real API responses as iOS decoding fixtures.
import { spawnSync } from "node:child_process";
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
const id = randomUUID();
await db.query("insert into auth.users (id, is_anonymous) values ($1, true)", [id]);
const token = await new SignJWT({ role: "authenticated" }).setProtectedHeader({ alg: "HS256" }).setSubject(id)
  .setAudience("authenticated").setExpirationTime("1h").sign(new TextEncoder().encode(SECRET));
const call = async (method: string, path: string, body?: unknown, extra: Record<string, string> = {}) => {
  const r = await app.request(path, { method, headers: { authorization: `Bearer ${token}`, "content-type": "application/json", ...extra }, body: body ? JSON.stringify(body) : undefined });
  return r.text();
};
const created = JSON.parse(await call("POST", "/v1/plans", { name: "Race plan", tier: "racer", start_date: "2026-11-30", days_per_week: 4,
  goal: { type: "target", target_seconds: 5400, race_date: "2027-03-13" }, benchmarks: { five_km_s: 1350 } }));
spawnSync("python3", ["-m", "hyrox_engine", "worker", "--once"], { cwd: "../engine", env: process.env, stdio: "inherit" });
const job = JSON.parse(await call("GET", `/v1/jobs/${created.job_id}`));
writeFileSync(`${out}/job.json`, JSON.stringify(job, null, 1));
await call("POST", `/v1/plans/${job.result.plan_id}/accept`);
writeFileSync(`${out}/plan.json`, await call("GET", `/v1/plans/${job.result.plan_id}`));
const tree = JSON.parse(await call("GET", `/v1/plans/${job.result.plan_id}`));
const first = tree.phases[0].weeks[0].sessions[0];
await call("POST", "/v1/logs", { session_id: first.id, completed_at: `${first.scheduled_on}T18:00:00.000Z`, status: "completed", duration_minutes: 45, rpe: 6 }, { "idempotency-key": "f1" });
writeFileSync(`${out}/today.json`, JSON.stringify(JSON.parse(await call("GET", `/v1/today?date=${first.scheduled_on}`)), null, 1));
writeFileSync(`${out}/plans.json`, JSON.stringify(JSON.parse(await call("GET", "/v1/plans")), null, 1));
writeFileSync(`${out}/error.json`, await call("GET", `/v1/plans/${randomUUID()}`));
await db.end();
