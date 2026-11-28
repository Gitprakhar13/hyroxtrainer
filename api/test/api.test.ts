/**
 * End-to-end tests: the real app, a real Postgres with every migration
 * applied, and the Python engine worker. Run with
 *
 *   scripts/with-test-db.sh npm --prefix api test
 *
 * The worker needs Python 3.11+ with psycopg (pip install "./engine[worker]").
 */
import { spawnSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { SignJWT } from "jose";
import { afterAll, beforeAll, describe, expect, it } from "vitest";
import { createApp } from "../src/app.js";
import { supabaseVerifier } from "../src/auth.js";
import { createPool, type Db } from "../src/db.js";

const SECRET = "test-secret-at-least-32-characters-long";
const engineDir = fileURLToPath(new URL("../../engine", import.meta.url));

let db: Db;
let app: ReturnType<typeof createApp>;

beforeAll(() => {
  if (!process.env.DATABASE_URL) throw new Error("DATABASE_URL is not set; use scripts/with-test-db.sh");
  db = createPool(process.env.DATABASE_URL);
  app = createApp({ db, verify: supabaseVerifier({ jwtSecret: SECRET }) });
});
afterAll(() => db.end());

// --- helpers ---------------------------------------------------------------

function addDays(d: string, n: number) {
  const t = new Date(`${d}T00:00:00Z`);
  t.setUTCDate(t.getUTCDate() + n);
  return t.toISOString().slice(0, 10);
}
const nextMonday = (() => {
  const t = new Date();
  t.setUTCDate(t.getUTCDate() + ((8 - t.getUTCDay()) % 7 || 7));
  return t.toISOString().slice(0, 10);
})();
const raceDay = addDays(nextMonday, 7 * 14 + 5); // Saturday of week 15

async function signedToken(sub: string, opts: { secret?: string; role?: string } = {}) {
  return new SignJWT({ role: opts.role ?? "authenticated" })
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(sub)
    .setAudience("authenticated")
    .setIssuedAt()
    .setExpirationTime("1h")
    .sign(new TextEncoder().encode(opts.secret ?? SECRET));
}

async function newUser() {
  const id = randomUUID();
  await db.query("insert into auth.users (id, is_anonymous) values ($1, true)", [id]);
  return { id, token: await signedToken(id) };
}

type User = Awaited<ReturnType<typeof newUser>>;

async function call(user: User | null, method: string, path: string, body?: unknown, headers: Record<string, string> = {}) {
  const res = await app.request(path, {
    method,
    headers: {
      ...(user ? { authorization: `Bearer ${user.token}` } : {}),
      ...(body !== undefined ? { "content-type": "application/json" } : {}),
      ...headers,
    },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : null };
}

function runWorker() {
  const out = spawnSync(process.env.PYTHON ?? "python3", ["-m", "hyrox_engine", "worker", "--once"], {
    cwd: engineDir,
    env: process.env,
    encoding: "utf8",
  });
  if (out.status !== 0) throw new Error(`worker failed: ${out.stderr}`);
}

const planBody = (over: Record<string, unknown> = {}) => ({
  name: "Chicago",
  tier: "racer",
  start_date: nextMonday,
  days_per_week: 4,
  goal: { type: "target", target_seconds: 5400, race_date: raceDay },
  benchmarks: { one_km_s: 240, stations_s: { "8": 300 } },
  ...over,
});

/** Create, generate and return the draft plan id. */
async function generatedPlan(user: User, over: Record<string, unknown> = {}) {
  const created = await call(user, "POST", "/v1/plans", planBody(over));
  expect(created.status).toBe(202);
  runWorker();
  const job = await call(user, "GET", `/v1/jobs/${created.body.job_id}`);
  expect(job.body.status).toBe("succeeded");
  return job.body.result.plan_id as string;
}

type Tree = { phases: { weeks: { number: number; start_date: string; sessions: { id: string; scheduled_on: string; type: string }[] }[] }[] };
const allWeeks = (tree: Tree) => tree.phases.flatMap((p) => p.weeks);

// --- tests -----------------------------------------------------------------

describe("auth", () => {
  it("rejects missing, forged and non-user tokens", async () => {
    expect((await call(null, "GET", "/v1/me")).status).toBe(401);
    const u = await newUser();
    const forged = { ...u, token: await signedToken(u.id, { secret: "another-secret-another-secret-123" }) };
    expect((await call(forged, "GET", "/v1/me")).status).toBe(401);
    const anon = { ...u, token: await signedToken(u.id, { role: "anon" }) };
    expect((await call(anon, "GET", "/v1/me")).status).toBe(401);
    const unknown = { id: randomUUID(), token: await signedToken(randomUUID()) };
    expect((await call(unknown, "GET", "/v1/me")).status).toBe(401);
  });

  it("accepts ES256 tokens signed with the project's published keys", async () => {
    const { generateKeyPair, exportJWK } = await import("jose");
    const { createServer } = await import("node:http");
    const { publicKey, privateKey } = await generateKeyPair("ES256");
    const jwk = { ...(await exportJWK(publicKey)), kid: "k1", alg: "ES256", use: "sig" };
    const server = createServer((req, res) => {
      res.setHeader("content-type", "application/json");
      res.end(JSON.stringify(req.url === "/auth/v1/.well-known/jwks.json" ? { keys: [jwk] } : {}));
    });
    await new Promise<void>((r) => server.listen(0, "127.0.0.1", r));
    const supabaseUrl = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
    try {
      const u = await newUser();
      const token = await new SignJWT({ role: "authenticated" })
        .setProtectedHeader({ alg: "ES256", kid: "k1" })
        .setSubject(u.id).setAudience("authenticated").setIssuer(`${supabaseUrl}/auth/v1`)
        .setIssuedAt().setExpirationTime("1h").sign(privateKey);
      const jwksApp = createApp({ db, verify: supabaseVerifier({ supabaseUrl }) });
      const ok = await jwksApp.request("/v1/me", { headers: { authorization: `Bearer ${token}` } });
      expect(ok.status).toBe(200);
      // An HS256 token is refused when no secret is configured.
      const hs = await jwksApp.request("/v1/me", { headers: { authorization: `Bearer ${u.token}` } });
      expect(hs.status).toBe(401);
    } finally {
      server.close();
    }
  });

  it("returns the caller", async () => {
    const u = await newUser();
    const me = await call(u, "GET", "/v1/me");
    expect(me.status).toBe(200);
    expect(me.body).toMatchObject({ id: u.id, is_guest: true, active_plan_id: null });
  });
});

describe("plan lifecycle", () => {
  it("creates, generates, previews, accepts, shows today and logs", async () => {
    const u = await newUser();
    const created = await call(u, "POST", "/v1/plans", planBody());
    expect(created.status).toBe(202);
    expect((await call(u, "GET", `/v1/jobs/${created.body.job_id}`)).body.status).toBe("queued");

    runWorker();
    const job = await call(u, "GET", `/v1/jobs/${created.body.job_id}`);
    expect(job.body).toMatchObject({ status: "succeeded", error: null });
    const planId = job.body.result.plan_id;

    const list = await call(u, "GET", "/v1/plans");
    expect(list.body.plans).toHaveLength(1);
    expect(list.body.plans[0]).toMatchObject({ id: planId, status: "draft", name: "Chicago" });

    const tree = await call(u, "GET", `/v1/plans/${planId}`);
    expect(tree.status).toBe(200);
    expect(allWeeks(tree.body)).toHaveLength(15);
    expect(tree.body.phases.map((p: { type: string }) => p.type)).toEqual(["base", "build", "peak", "taper"]);
    expect(tree.body.targets.run_seconds).toHaveLength(8);
    expect(tree.body.prediction.total_seconds).toBeGreaterThan(0);
    expect(tree.body.goal).toMatchObject({ type: "target", target_seconds: 5400, race_date: raceDay });
    const firstSession = allWeeks(tree.body)[0]!.sessions[0]!;
    expect(firstSession).toHaveProperty("blocks");

    // Nothing is tracked until the draft is accepted.
    expect((await call(u, "GET", `/v1/today?date=${firstSession.scheduled_on}`)).body.plan).toBeNull();
    const accepted = await call(u, "POST", `/v1/plans/${planId}/accept`);
    expect(accepted.body.status).toBe("active");
    expect((await call(u, "POST", `/v1/plans/${planId}/accept`)).status).toBe(409);
    expect((await call(u, "GET", "/v1/me")).body.active_plan_id).toBe(planId);

    const today = await call(u, "GET", `/v1/today?date=${firstSession.scheduled_on}`);
    expect(today.body.plan).toMatchObject({ id: planId, days_to_race: (Date.parse(raceDay) - Date.parse(firstSession.scheduled_on)) / 86_400_000 });
    expect(today.body.week).toMatchObject({ number: 1, phase: "base" });
    expect(today.body.sessions.map((s: { id: string }) => s.id)).toEqual([firstSession.id]);
    expect(today.body.sessions[0].blocks.length).toBeGreaterThan(0);
    expect(today.body.next_session.scheduled_on > firstSession.scheduled_on).toBe(true);

    // Logging needs an Idempotency-Key, and a retry returns the same log.
    const logBody = { session_id: firstSession.id, completed_at: `${firstSession.scheduled_on}T18:00:00Z`, status: "completed", duration_minutes: 47, rpe: 6 };
    expect((await call(u, "POST", "/v1/logs", logBody)).status).toBe(400);
    const log = await call(u, "POST", "/v1/logs", logBody, { "idempotency-key": "k-1" });
    expect(log.status).toBe(201);
    expect(log.body).toMatchObject({ plan_id: planId, kind: "run", load: 282, pain_flag: false });
    const retry = await call(u, "POST", "/v1/logs", logBody, { "idempotency-key": "k-1" });
    expect(retry.status).toBe(200);
    expect(retry.body.id).toBe(log.body.id);
    const events = await db.query("select count(*)::int as n from ops.outbox where event_type = 'log.created' and aggregate_id = $1", [log.body.id]);
    expect(events.rows[0].n).toBe(1);

    const patched = await call(u, "PATCH", `/v1/logs/${log.body.id}`, { rpe: 8, pain_flag: true, notes: "left knee" });
    expect(patched.body).toMatchObject({ rpe: 8, pain_flag: true, load: 376 });
    expect((await call(u, "PATCH", `/v1/logs/${log.body.id}`, { user_id: randomUUID() })).status).toBe(400);

    const todayAgain = await call(u, "GET", `/v1/today?date=${firstSession.scheduled_on}`);
    expect(todayAgain.body.logs.map((l: { id: string }) => l.id)).toEqual([log.body.id]);
    const logs = await call(u, "GET", `/v1/logs?from=${firstSession.scheduled_on}&to=${firstSession.scheduled_on}`);
    expect(logs.body.logs).toHaveLength(1);
  });

  it("logs unplanned work against the active plan", async () => {
    const u = await newUser();
    const log = await call(u, "POST", "/v1/logs", { completed_at: new Date().toISOString(), status: "completed", kind: "other", duration_minutes: 60, rpe: 5 }, { "idempotency-key": "hike" });
    expect(log.status).toBe(201);
    expect(log.body).toMatchObject({ plan_id: null, session_id: null, kind: "other" });
  });

  it("wakes the worker after queueing, and still answers if it is down", async () => {
    let wakes = 0;
    const woken = createApp({ db, verify: supabaseVerifier({ jwtSecret: SECRET }), wakeWorker: async () => { wakes++; } });
    const u = await newUser();
    const res = await woken.request("/v1/plans", {
      method: "POST",
      headers: { authorization: `Bearer ${u.token}`, "content-type": "application/json" },
      body: JSON.stringify(planBody()),
    });
    expect(res.status).toBe(202);
    expect(wakes).toBe(1);
    const { workerWaker } = await import("../src/worker.js");
    await workerWaker({ url: "http://127.0.0.1:9", token: "t", timeoutMs: 500 })(); // nothing listening: logs, no throw
  });

  it("dedupes plan creation by Idempotency-Key", async () => {
    const u = await newUser();
    const a = await call(u, "POST", "/v1/plans", planBody(), { "idempotency-key": "p-1" });
    const b = await call(u, "POST", "/v1/plans", planBody(), { "idempotency-key": "p-1" });
    expect(b.body).toEqual(a.body);
    const goals = await db.query("select count(*)::int as n from plans.goals where user_id = $1", [u.id]);
    expect(goals.rows[0].n).toBe(1);
  });

  it("validates the request", async () => {
    const u = await newUser();
    expect((await call(u, "POST", "/v1/plans", planBody({ tier: "elite" }))).status).toBe(400);
    expect((await call(u, "POST", "/v1/plans", planBody({ goal: { type: "target" } }))).status).toBe(400);
    expect((await call(u, "POST", "/v1/plans", planBody({ start_date: "2020-01-06" }))).status).toBe(422);
    expect((await call(u, "POST", "/v1/plans", planBody({ goal: { type: "finish", race_date: nextMonday } }))).status).toBe(422);
  });

  it("needs health consent for injuries and limits", async () => {
    const u = await newUser();
    const body = planBody({ constraints: { avoid_body_areas: ["knees"] } });
    const refused = await call(u, "POST", "/v1/plans", body);
    expect(refused.status).toBe(403);
    expect(refused.body.error.code).toBe("consent_required");
    await db.query("insert into health.consents (user_id, scope, policy_version) values ($1, 'health_data', 'v1')", [u.id]);
    const planId = await generatedPlan(u, { constraints: { avoid_body_areas: ["knees"] } });
    const tree = await call(u, "GET", `/v1/plans/${planId}`);
    const exercises = new Set(allWeeks(tree.body).flatMap((w) => w.sessions.flatMap((s) => (s as unknown as { blocks: { exercise_id: string }[] }).blocks.map((b) => b.exercise_id))));
    // Sore knees: train around it. Running stays, knee-loaded moves go.
    expect(exercises.has("run")).toBe(true);
    expect(exercises.has("burpee_broad_jump")).toBe(false);
    expect(exercises.has("back_squat")).toBe(false);
  });

  it("passes the athlete's details to the engine, with health consent", async () => {
    const u = await newUser();
    const athlete = { experience: "first_race", age: 36, height_cm: 180, weight_kg: 86, sex: "men" };
    expect((await call(u, "POST", "/v1/plans", planBody({ athlete }))).status).toBe(403);
    await db.query("insert into health.consents (user_id, scope, policy_version) values ($1, 'health_data', 'v1')", [u.id]);
    const res = await call(u, "POST", "/v1/plans", planBody({ athlete }));
    expect(res.status).toBe(202);
    const { rows } = await db.query("select payload from ops.jobs where id = $1", [res.body.job_id]);
    expect(rows[0].payload.request.athlete).toEqual(athlete);
    expect((await call(u, "POST", "/v1/plans", planBody({ athlete: { age: 7 } }))).status).toBe(400);
  });

  it("grants, lists and revokes consents", async () => {
    const u = await newUser();
    const first = await call(u, "POST", "/v1/me/consents", { scope: "health_data", policy_version: "v1" });
    expect(first.status).toBe(201);
    const again = await call(u, "POST", "/v1/me/consents", { scope: "health_data", policy_version: "v1" });
    expect(again.body.granted_at).toBe(first.body.granted_at);
    expect((await call(u, "GET", "/v1/me/consents")).body.consents.map((c: { scope: string }) => c.scope)).toEqual(["health_data"]);
    expect((await call(u, "POST", "/v1/plans", planBody({ constraints: { avoid_body_areas: ["knees"] } }))).status).toBe(202);
    expect((await call(u, "DELETE", "/v1/me/consents/health_data")).status).toBe(204);
    expect((await call(u, "GET", "/v1/me/consents")).body.consents).toEqual([]);
    expect((await call(u, "POST", "/v1/me/consents", { scope: "everything", policy_version: "v1" })).status).toBe(400);
    // Dated labels like the app's health_sync terms version fit.
    const sync = await call(u, "POST", "/v1/me/consents", { scope: "health_sync", policy_version: "health-sync-2026-11-28" });
    expect(sync.status).toBe(201);
  });

  it("switches plans, pausing the old one, and archives", async () => {
    const u = await newUser();
    const first = await generatedPlan(u);
    const second = await generatedPlan(u, { name: "Base block", goal: { type: "finish" } });
    await call(u, "POST", `/v1/plans/${first}/accept`);
    await call(u, "POST", `/v1/plans/${second}/accept`);
    const status = async (id: string) => (await call(u, "GET", `/v1/plans/${id}`)).body.status;
    expect(await status(first)).toBe("paused");
    expect(await status(second)).toBe("active");

    expect((await call(u, "POST", `/v1/plans/${first}/activate`)).body.status).toBe("active");
    expect(await status(second)).toBe("paused");

    await call(u, "POST", `/v1/plans/${first}/archive`);
    expect((await call(u, "GET", "/v1/me")).body.active_plan_id).toBeNull();
    expect((await call(u, "POST", `/v1/plans/${first}/activate`)).status).toBe(409);
    expect((await call(u, "GET", "/v1/plans")).body.plans.map((p: { id: string }) => p.id)).toEqual([second]);
    expect((await call(u, "GET", "/v1/plans?include_archived=true")).body.plans).toHaveLength(2);
  });

  it("deletes a paused plan but never the active one, and keeps logged workouts", async () => {
    const u = await newUser();
    const first = await generatedPlan(u);
    const second = await generatedPlan(u, { name: "Base block", goal: { type: "finish" } });
    await call(u, "POST", `/v1/plans/${first}/accept`);
    const tree = (await call(u, "GET", `/v1/plans/${first}`)).body as Tree;
    const session = allWeeks(tree)[0]!.sessions[0]!;
    const log = await call(u, "POST", "/v1/logs",
      { session_id: session.id, completed_at: new Date().toISOString(), status: "completed", duration_minutes: 40 },
      { "idempotency-key": "del-1" });
    expect(log.status).toBe(201);

    expect((await call(u, "DELETE", `/v1/plans/${first}`)).status).toBe(409);
    expect((await call(u, "GET", `/v1/plans/${first}`)).body.status).toBe("active");

    await call(u, "POST", `/v1/plans/${second}/accept`);
    const goal = (await db.query("select goal_id from plans.plans where id = $1", [first])).rows[0].goal_id;
    expect((await call(u, "DELETE", `/v1/plans/${first}`)).status).toBe(204);
    expect((await call(u, "GET", `/v1/plans/${first}`)).status).toBe(404);
    expect((await call(u, "DELETE", `/v1/plans/${first}`)).status).toBe(404);
    expect((await call(u, "GET", "/v1/plans?include_archived=true")).body.plans.map((p: { id: string }) => p.id)).toEqual([second]);
    expect((await db.query("select 1 from plans.goals where id = $1", [goal])).rowCount).toBe(0);
    expect((await call(u, "GET", "/v1/me")).body.active_plan_id).toBe(second);

    const logs = (await call(u, "GET", "/v1/logs")).body.logs;
    expect(logs).toHaveLength(1);
    expect(logs[0]).toMatchObject({ id: log.body.id, plan_id: null, session_id: null, duration_minutes: 40 });

    // A draft that was never started can be deleted too.
    const draft = await generatedPlan(u, { name: "Spare" });
    expect((await call(u, "DELETE", `/v1/plans/${draft}`)).status).toBe(204);
  });
});

describe("session edits", () => {
  it("moves within the week onto a free day, skips, and versions each change", async () => {
    const u = await newUser();
    const planId = await generatedPlan(u);
    await call(u, "POST", `/v1/plans/${planId}/accept`);
    const tree = (await call(u, "GET", `/v1/plans/${planId}`)).body as Tree;
    const week = allWeeks(tree)[0]!;
    const [a, b] = week.sessions;
    const taken = new Set(week.sessions.map((s) => s.scheduled_on));
    const free = [0, 1, 2, 3, 4, 5, 6].map((i) => addDays(week.start_date, i)).find((d) => !taken.has(d))!;

    expect((await call(u, "PATCH", `/v1/sessions/${a!.id}`, { scheduled_on: addDays(week.start_date, 7) })).status).toBe(422);
    expect((await call(u, "PATCH", `/v1/sessions/${a!.id}`, { scheduled_on: b!.scheduled_on })).status).toBe(409);
    const moved = await call(u, "PATCH", `/v1/sessions/${a!.id}`, { scheduled_on: free });
    expect(moved.status).toBe(200);
    expect(moved.body).toMatchObject({ scheduled_on: free, source: "edited" });
    const skipped = await call(u, "PATCH", `/v1/sessions/${b!.id}`, { status: "skipped" });
    expect(skipped.body.status).toBe("skipped");

    const after = (await call(u, "GET", `/v1/plans/${planId}`)).body;
    expect(after.current_version).toBe(3);
    const versions = await db.query("select version, created_by, diff from plans.plan_versions where plan_id = $1 order by version", [planId]);
    expect(versions.rows.map((r) => r.created_by)).toEqual(["generator", "user_edit", "user_edit"]);
    expect(versions.rows[1].diff).toMatchObject({ session_id: a!.id, after: { scheduled_on: free } });
  });
});

describe("isolation", () => {
  it("never shows or changes another person's data", async () => {
    const owner = await newUser();
    const other = await newUser();
    const created = await call(owner, "POST", "/v1/plans", planBody());
    runWorker();
    const planId = (await call(owner, "GET", `/v1/jobs/${created.body.job_id}`)).body.result.plan_id;
    const tree = (await call(owner, "GET", `/v1/plans/${planId}`)).body as Tree;
    const session = allWeeks(tree)[0]!.sessions[0]!;
    const log = await call(owner, "POST", "/v1/logs", { session_id: session.id, completed_at: new Date().toISOString(), status: "skipped" }, { "idempotency-key": "x" });

    expect((await call(other, "GET", `/v1/jobs/${created.body.job_id}`)).status).toBe(404);
    expect((await call(other, "GET", `/v1/plans/${planId}`)).status).toBe(404);
    expect((await call(other, "POST", `/v1/plans/${planId}/accept`)).status).toBe(404);
    expect((await call(other, "POST", `/v1/plans/${planId}/archive`)).status).toBe(404);
    expect((await call(other, "DELETE", `/v1/plans/${planId}`)).status).toBe(404);
    expect((await call(other, "PATCH", `/v1/sessions/${session.id}`, { status: "skipped" })).status).toBe(404);
    expect((await call(other, "PATCH", `/v1/logs/${log.body.id}`, { rpe: 1 })).status).toBe(404);
    expect((await call(other, "POST", "/v1/logs", { session_id: session.id, completed_at: new Date().toISOString(), status: "skipped" }, { "idempotency-key": "y" })).status).toBe(404);
    expect((await call(other, "GET", "/v1/plans")).body.plans).toEqual([]);
    expect((await call(other, "GET", "/v1/logs")).body.logs).toEqual([]);
    expect((await call(other, "GET", "/v1/plans/not-a-uuid")).status).toBe(404);
  });
});

describe("feedback loop", () => {
  const today = new Date().toISOString().slice(0, 10);

  it("needs the health_sync consent, then computes readiness from uploads", async () => {
    const u = await newUser();
    const planId = await generatedPlan(u);
    await call(u, "POST", `/v1/plans/${planId}/accept`);
    const days = Array.from({ length: 9 }, (_, i) => ({
      date: addDays(today, i - 8),
      resting_hr: i >= 7 ? 60 : 50,
      hrv_ms: i >= 7 ? 40 : 60,
      sleep_minutes: 420,
    }));
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days })).status).toBe(403);
    await call(u, "POST", "/v1/me/consents", { scope: "health_sync", policy_version: "2026-11" });
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days: [{ date: addDays(today, 3) }] })).status).toBe(422);
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days: [{ date: today, hrv_ms: 1 }] })).status).toBe(400);
    const up = await call(u, "PUT", "/v1/me/daily-metrics", { days });
    expect(up.status).toBe(200);
    expect(up.body.stored).toBe(9);
    // A second upload before the worker runs reuses the queued job.
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days })).body.job_id).toBe(up.body.job_id);
    runWorker();
    expect((await call(u, "GET", `/v1/jobs/${up.body.job_id}`)).body.status).toBe("succeeded");

    const t = await call(u, "GET", `/v1/today?date=${today}`);
    expect(t.body.readiness).toMatchObject({ date: today, status: "red", hrv_vs_baseline_pct: -30, resting_hr_vs_baseline_bpm: 8.6 });
    const state = await call(u, "GET", "/v1/me/athlete-state");
    expect(state.body).toMatchObject({ date: today, readiness: "red", low_recovery_days_14d: 2, plan_id: planId });
    const audit = await db.query("select count(*)::int as n from ops.audit_log where subject_user_id = $1 and actor_type = 'engine'", [u.id]);
    expect(audit.rows[0].n).toBeGreaterThan(0);

    // Turning sharing off deletes the uploads and the readiness built on them.
    expect((await call(u, "DELETE", "/v1/me/consents/health_sync")).status).toBe(204);
    const left = await db.query("select count(*)::int as n from metrics.daily_metrics where user_id = $1", [u.id]);
    expect(left.rows[0].n).toBe(0);
    expect((await call(u, "GET", `/v1/today?date=${today}`)).body.readiness).toBeNull();
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days })).body.error.code).toBe("consent_required");

    // Apple Health workouts keep their source.
    const hk = await call(u, "POST", "/v1/logs",
      { completed_at: `${today}T07:00:00Z`, status: "completed", kind: "run", duration_minutes: 40, rpe: 4, avg_hr: 148, distance_m: 7000, source: "healthkit" },
      { "idempotency-key": "hk-1" });
    expect(hk.body).toMatchObject({ source: "healthkit", avg_hr: 148 });
  });

  it("registers a phone for coach notifications and forgets it on sign-out", async () => {
    const a = await newUser();
    const b = await newUser();
    const token = "a1".repeat(32);
    expect((await call(a, "PUT", "/v1/me/push-token", { token: "nope", environment: "production" })).status).toBe(400);
    expect((await call(a, "PUT", "/v1/me/push-token", { token, environment: "production", timezone: "Mars/Base" })).status).toBe(400);
    expect((await call(a, "PUT", "/v1/me/push-token", { token: token.toUpperCase(), environment: "sandbox", timezone: "America/Chicago" })).status).toBe(204);
    let rows = await db.query("select user_id, environment, timezone from notify.devices where token = $1", [token]);
    expect(rows.rows).toEqual([{ user_id: a.id, environment: "sandbox", timezone: "America/Chicago" }]);
    // The same phone signed in as someone else moves to them.
    expect((await call(b, "PUT", "/v1/me/push-token", { token, environment: "production" })).status).toBe(204);
    rows = await db.query("select user_id, timezone from notify.devices where token = $1", [token]);
    expect(rows.rows).toEqual([{ user_id: b.id, timezone: "America/New_York" }]);
    // Only the owner can remove it.
    expect((await call(a, "DELETE", `/v1/me/push-token/${token}`)).status).toBe(204);
    expect((await db.query("select 1 from notify.devices where token = $1", [token])).rowCount).toBe(1);
    expect((await call(b, "DELETE", `/v1/me/push-token/${token}`)).status).toBe(204);
    expect((await db.query("select 1 from notify.devices where token = $1", [token])).rowCount).toBe(0);
  });

  it("turns a pain flag into a suggestion the athlete accepts as a new plan version", async () => {
    const u = await newUser();
    const planId = await generatedPlan(u);
    await call(u, "POST", `/v1/plans/${planId}/accept`);
    const tree = await call(u, "GET", `/v1/plans/${planId}`);
    const week1 = allWeeks(tree.body)[0]!.sessions;
    const first = week1[0]!;
    const log = await call(u, "POST", "/v1/logs",
      { session_id: first.id, completed_at: `${first.scheduled_on}T18:00:00Z`, status: "completed", duration_minutes: 40, rpe: 6, pain_flag: true },
      { "idempotency-key": "pain-1" });
    expect(log.status).toBe(201);
    runWorker();

    const list = await call(u, "GET", "/v1/suggestions");
    expect(list.body.suggestions).toHaveLength(1);
    const s1 = list.body.suggestions[0];
    expect(s1).toMatchObject({ rule_id: "S1", group: "safety", scope: "week", status: "pending", plan_id: planId });
    expect(s1.change.op).toBe("swap");
    expect(s1.affects.sessions).toBe(s1.change.session_ids.length);
    expect((await call(u, "GET", `/v1/today?date=${first.scheduled_on}`)).body.suggestion.id).toBe(s1.id);

    // Someone else can neither see nor accept it.
    const other = await newUser();
    expect((await call(other, "POST", `/v1/suggestions/${s1.id}/accept`)).status).toBe(404);
    expect((await call(other, "GET", "/v1/suggestions")).body.suggestions).toEqual([]);

    const acc = await call(u, "POST", `/v1/suggestions/${s1.id}/accept`);
    expect(acc.status).toBe(202);
    expect(acc.body.suggestion.status).toBe("applying");
    expect((await call(u, "POST", `/v1/suggestions/${s1.id}/accept`)).body.job_id).toBe(acc.body.job_id);
    runWorker();
    const job = await call(u, "GET", `/v1/jobs/${acc.body.job_id}`);
    expect(job.body).toMatchObject({ status: "succeeded", result: { plan_id: planId, version: 2 } });

    const { rows } = await db.query("select type, title from plans.sessions where id = any($1)", [s1.change.session_ids]);
    expect(rows.every((r) => r.type === "recovery" && r.title === "Recovery (low impact)")).toBe(true);
    const v = await db.query("select created_by, suggestion_id from plans.plan_versions where plan_id = $1 and version = 2", [planId]);
    expect(v.rows[0]).toEqual({ created_by: "suggestion", suggestion_id: s1.id });
    expect((await call(u, "GET", "/v1/suggestions?status=accepted")).body.suggestions[0].id).toBe(s1.id);
    expect((await call(u, "POST", `/v1/suggestions/${s1.id}/decline`)).status).toBe(409);
    const events = await db.query(
      "select event_type from ops.outbox where aggregate_id = $1 order by id", [s1.id]);
    expect(events.rows.map((r) => r.event_type)).toEqual(["suggestion.created", "suggestion.resolved"]);
  });

  it("rebuilds the weeks ahead for an accepted program change, and records declines", async () => {
    const u = await newUser();
    const planId = await generatedPlan(u);
    await call(u, "POST", `/v1/plans/${planId}/accept`);
    const weeks = allWeeks((await call(u, "GET", `/v1/plans/${planId}`)).body);
    const from = weeks[4]!.start_date;
    const before = await db.query(
      "select id, target_minutes from plans.sessions where plan_id = $1 and scheduled_on >= $2", [planId, from]);
    const loadBefore = await db.query("select sum(planned_load)::int as n from plans.weeks where plan_id = $1 and start_date >= $2", [planId, from]);

    const insert = (rule: string, change: unknown) => db.query(
      `insert into engine.suggestions (user_id, plan_id, rule_id, rule_group, scope, trigger, title, reason, change,
          affects_from, rules_version, plan_version, expires_at)
       values ($1, $2, $3, 'safety', 'program', 'weekly', 'Lower the load', 'Injury risk is rising', $4, $5, 'test', 1,
               now() + interval '7 days') returning id`,
      [u.id, planId, rule, change, from]);
    const pc = (await insert("PC-risk", { op: "regenerate", from_date: from, volume_factor: 0.85 })).rows[0].id;
    const other = (await insert("A1", { op: "regenerate", from_date: from, days_per_week: 3 })).rows[0].id;

    const declined = await call(u, "POST", `/v1/suggestions/${other}/decline`, { reason: "I like 4 days" });
    expect(declined.body.suggestion).toMatchObject({ status: "declined" });
    expect((await call(u, "POST", `/v1/suggestions/${other}/accept`)).status).toBe(409);

    const acc = await call(u, "POST", `/v1/suggestions/${pc}/accept`);
    expect(acc.status).toBe(202);
    runWorker();
    expect((await call(u, "GET", `/v1/jobs/${acc.body.job_id}`)).body.status).toBe("succeeded");

    const after = await db.query("select id from plans.sessions where plan_id = $1 and scheduled_on >= $2", [planId, from]);
    expect(after.rows.length).toBeGreaterThan(0);
    const oldIds = new Set(before.rows.map((r) => r.id));
    expect(after.rows.some((r) => oldIds.has(r.id))).toBe(false);
    const earlier = await db.query("select count(*)::int as n from plans.sessions where plan_id = $1 and scheduled_on < $2", [planId, from]);
    expect(earlier.rows[0].n).toBeGreaterThan(0);
    const loadAfter = await db.query("select sum(planned_load)::int as n from plans.weeks where plan_id = $1 and start_date >= $2", [planId, from]);
    expect(loadAfter.rows[0].n).toBeLessThan(loadBefore.rows[0].n);
    expect((await call(u, "GET", `/v1/plans/${planId}`)).status).toBe(200);
  });
});

describe("account", () => {
  it("edits the profile but never the email", async () => {
    const u = await newUser();
    await db.query("update identity.users set email = 'a@example.com', is_guest = false where id = $1", [u.id]);
    const edited = await call(u, "PATCH", "/v1/me", { username: "alex_runs", display_name: "Alex", name_source: "username" });
    expect(edited.status).toBe(200);
    expect(edited.body).toMatchObject({ username: "alex_runs", display_name: "Alex", name_source: "username", email: "a@example.com" });
    expect((await call(u, "GET", "/v1/me")).body.username).toBe("alex_runs");

    const email = await call(u, "PATCH", "/v1/me", { email: "b@example.com" });
    expect(email.status).toBe(422);
    expect(email.body.error.code).toBe("email_immutable");
    expect((await call(u, "PATCH", "/v1/me", { username: "no spaces" })).status).toBe(400);
    expect((await call(u, "PATCH", "/v1/me", { display_name: "" })).status).toBe(400);
    expect((await call(u, "GET", "/v1/me")).body.email).toBe("a@example.com");

    const other = await newUser();
    const taken = await call(other, "PATCH", "/v1/me", { username: "ALEX_RUNS" });
    expect(taken.status).toBe(409);
    expect(taken.body.error.code).toBe("username_taken");
    // Clearing the tag frees it.
    expect((await call(u, "PATCH", "/v1/me", { username: null })).body.username).toBeNull();
    expect((await call(other, "PATCH", "/v1/me", { username: "alex_runs" })).status).toBe(200);
  });

  it("sets, reads and removes the account photo", async () => {
    const u = await newUser();
    expect((await call(u, "GET", "/v1/me/photo")).status).toBe(404);
    const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3, 0xff, 0xd9]);
    const put = await call(u, "PUT", "/v1/me/photo", { content_type: "image/jpeg", data: jpeg.toString("base64") });
    expect(put.status).toBe(200);
    expect((await call(u, "GET", "/v1/me")).body.photo_updated_at).toBe(put.body.photo_updated_at);

    const res = await app.request("/v1/me/photo", { headers: { authorization: `Bearer ${u.token}` } });
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toBe("image/jpeg");
    expect(Buffer.from(await res.arrayBuffer()).equals(jpeg)).toBe(true);

    const big = Buffer.alloc(300 * 1024, 1).toString("base64");
    expect((await call(u, "PUT", "/v1/me/photo", { content_type: "image/jpeg", data: big })).status).toBe(400);
    expect((await call(u, "PUT", "/v1/me/photo", { content_type: "image/gif", data: "R0lG" })).status).toBe(400);

    expect((await call(u, "DELETE", "/v1/me/photo")).status).toBe(204);
    expect((await call(u, "GET", "/v1/me")).body.photo_updated_at).toBeNull();
  });

  it("deletes the account and everything in it", async () => {
    const u = await newUser();
    await call(u, "POST", "/v1/me/consents", { scope: "health_data", policy_version: "2026-11" });
    const created = await call(u, "POST", "/v1/plans", planBody());
    runWorker();
    const planId = (await call(u, "GET", `/v1/jobs/${created.body.job_id}`)).body.result.plan_id;
    await call(u, "POST", `/v1/plans/${planId}/accept`);
    const session = allWeeks((await call(u, "GET", `/v1/plans/${planId}`)).body)[0]!.sessions[0]!;
    await call(u, "POST", "/v1/logs", { session_id: session.id, completed_at: `${session.scheduled_on}T18:00:00Z`,
      status: "completed", duration_minutes: 40, rpe: 5 }, { "idempotency-key": `del-${u.id}` });
    await call(u, "PUT", "/v1/me/photo", { content_type: "image/png", data: "iVBORw0KGgo=" });
    await call(u, "PATCH", "/v1/me", { username: `del_${u.id.slice(0, 8)}` });
    const bystander = await newUser();
    await call(bystander, "PATCH", "/v1/me", { display_name: "Still here" });

    expect((await call(u, "DELETE", "/v1/me")).status).toBe(204);

    // The token no longer works, and nothing that was theirs is left.
    expect((await call(u, "GET", "/v1/me")).status).toBe(401);
    const tables = await db.query<{ t: string }>(
      `select table_schema || '.' || table_name as t from information_schema.columns
        where column_name = 'user_id' and table_schema not in ('pg_catalog', 'information_schema')`,
    );
    for (const { t } of tables.rows) {
      const left = await db.query(`select count(*)::int as n from ${t} where user_id = $1`, [u.id]);
      expect([t, left.rows[0].n]).toEqual([t, 0]);
    }
    for (const t of ["auth.users", "identity.users"]) {
      expect((await db.query(`select count(*)::int as n from ${t} where id = $1`, [u.id])).rows[0].n).toBe(0);
    }
    expect((await db.query("select count(*)::int as n from plans.plans where id = $1", [planId])).rows[0].n).toBe(0);
    const audit = await db.query("select action, resource from ops.audit_log where subject_user_id = $1", [u.id]);
    expect(audit.rows).toContainEqual({ action: "delete", resource: "account" });
    expect((await call(bystander, "GET", "/v1/me")).body.display_name).toBe("Still here");
  });
});

describe("OpenAPI", () => {
  it("documents every route the app serves", () => {
    const spec = readFileSync(new URL("../openapi.yaml", import.meta.url), "utf8");
    const routes = app.routes
      .filter((r) => r.method !== "ALL" && r.path.startsWith("/v1/"))
      .map((r) => `${r.method.toLowerCase()} ${r.path.replace(/:(\w+)/g, "{$1}")}`);
    const documented = new Set<string>();
    let current = "";
    for (const line of spec.split("\n")) {
      const path = line.match(/^  (\/v1\/\S+):\s*$/);
      if (path) current = path[1]!;
      const method = line.match(/^    (get|post|patch|put|delete):/);
      if (method && current) documented.add(`${method[1]} ${current}`);
    }
    expect([...new Set(routes)].filter((r) => !documented.has(r))).toEqual([]);
    expect([...documented].filter((r) => !routes.includes(r))).toEqual([]);
  });
});
