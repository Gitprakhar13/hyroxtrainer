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
import { appleRevoker } from "../src/apple.js";
import { supabaseVerifier } from "../src/auth.js";
import { createPool, type Db } from "../src/db.js";
import { openRequest } from "../src/healthBox.js";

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

  it("keeps the timer's splits in order, with rounds and changeovers", async () => {
    const u = await newUser();
    const at = new Date().toISOString();
    const log = await call(u, "POST", "/v1/logs", {
      completed_at: at, status: "completed", kind: "stations", duration_minutes: 8, rpe: 7,
      block_results: [
        { exercise_id: "sled_push", position: 2, distance_m: 50, duration_s: 100, load_kg: 152 },
        // A block that's no longer in the plan: the split still counts.
        { block_id: randomUUID(), exercise_id: "run", position: 0, round: 1, distance_m: 1000, duration_s: 300, pace_s_km: 300 },
        { kind: "changeover", position: 1, duration_s: 25 },
      ],
    }, { "idempotency-key": "splits" });
    expect(log.status).toBe(201);
    expect(log.body.block_results).toMatchObject([
      { exercise_id: "run", kind: "work", block_id: null, position: 0, round: 1, duration_s: 300, pace_s_km: 300 },
      { exercise_id: null, kind: "changeover", position: 1, duration_s: 25 },
      { exercise_id: "sled_push", kind: "work", position: 2, distance_m: 50 },
    ]);
    const bad = { completed_at: at, status: "completed", kind: "run", duration_minutes: 5, block_results: [{ kind: "nap", position: 0 }] };
    expect((await call(u, "POST", "/v1/logs", bad, { "idempotency-key": "bad" })).status).toBe(400);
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

  it("limits plan builds per day, but never a repeated request", async () => {
    const u = await newUser();
    for (let i = 0; i < 10; i++) {
      expect((await call(u, "POST", "/v1/plans", planBody(), { "idempotency-key": `d-${i}` })).status).toBe(202);
    }
    const over = await call(u, "POST", "/v1/plans", planBody());
    expect(over.status).toBe(429);
    expect(over.body.error.code).toBe("too_many_plans");
    expect((await call(u, "POST", "/v1/plans", planBody(), { "idempotency-key": "d-0" })).status).toBe(202);
    expect((await call(await newUser(), "POST", "/v1/plans", planBody())).status).toBe(202);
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
    // Agreeing to new terms replaces the old agreement.
    await call(u, "POST", "/v1/me/consents", { scope: "health_data", policy_version: "v2" });
    expect((await call(u, "GET", "/v1/me/consents")).body.consents).toMatchObject([{ scope: "health_data", policy_version: "v2" }]);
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

  it("adds a 5 km time later and recomputes the prediction", async () => {
    const u = await newUser();
    const id = await generatedPlan(u, { name: "Finisher", tier: "finisher", goal: { type: "finish" }, benchmarks: undefined });
    const before = (await call(u, "GET", `/v1/plans/${id}`)).body;
    expect(before.prediction).toBeNull();
    expect((await call(u, "POST", `/v1/plans/${id}/benchmarks`, { five_km_s: 90 })).status).toBe(400);
    const other = await newUser();
    expect((await call(other, "POST", `/v1/plans/${id}/benchmarks`, { five_km_s: 1680 })).status).toBe(404);

    const queued = await call(u, "POST", `/v1/plans/${id}/benchmarks`, { five_km_s: 1680 });
    expect(queued.status).toBe(202);
    runWorker();
    expect((await call(u, "GET", `/v1/jobs/${queued.body.job_id}`)).body.status).toBe("succeeded");
    const after = (await call(u, "GET", `/v1/plans/${id}`)).body;
    expect(after.benchmarks.five_km_s).toBe(1680);
    expect(after.prediction.total_seconds).toBeGreaterThan(0);
    expect(after.targets.station_seconds).toHaveLength(8);
    expect(allWeeks(after).length).toBe(allWeeks(before).length);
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
    // The reason is kept with the session, without another plan version.
    const why = await call(u, "PATCH", `/v1/sessions/${b!.id}`, { status: "skipped", skip_reason: "travel" });
    expect(why.body).toMatchObject({ status: "skipped", skip_reason: "travel" });
    expect((await call(u, "PATCH", `/v1/sessions/${b!.id}`, { scheduled_on: b!.scheduled_on, skip_reason: "x" })).status).toBe(400);

    const after = (await call(u, "GET", `/v1/plans/${planId}`)).body;
    expect(after.current_version).toBe(3);
    const versions = await db.query("select version, created_by, diff from plans.plan_versions where plan_id = $1 order by version", [planId]);
    expect(versions.rows.map((r) => r.created_by)).toEqual(["generator", "user_edit", "user_edit"]);
    expect(versions.rows[1].diff).toMatchObject({ session_id: a!.id, after: { scheduled_on: free } });

    const kept = allWeeks(after as Tree)[0]!.sessions.find((s) => s.id === b!.id);
    expect(kept).toMatchObject({ skip_reason: "travel" });
    const undone = await call(u, "PATCH", `/v1/sessions/${b!.id}`, { status: "planned" });
    expect(undone.body).toMatchObject({ status: "planned", skip_reason: null });
  });
});

describe("workout history", () => {
  it("pages through more than 200 logs without losing or repeating one", async () => {
    const u = await newUser();
    const other = await newUser();
    // Pairs share a time, so a page can end in the middle of a tie.
    await db.query(
      `insert into training.workout_logs (user_id, completed_at, status, kind, duration_minutes)
       select $1, now() - make_interval(days => n / 2), 'completed', 'run', 30 from generate_series(0, 449) n`,
      [u.id],
    );
    const seen: string[] = [];
    let cursor: string | null = null;
    let pages = 0;
    do {
      const page: { body: { logs: { id: string }[]; next_cursor: string | null } } =
        await call(u, "GET", `/v1/logs${cursor ? `?cursor=${cursor}` : ""}`);
      seen.push(...page.body.logs.map((l) => l.id));
      cursor = page.body.next_cursor;
      pages += 1;
    } while (cursor && pages < 10);
    expect(pages).toBe(3);
    expect(seen).toHaveLength(450);
    expect(new Set(seen).size).toBe(450);
    expect((await call(other, "GET", `/v1/logs?cursor=${seen[0]}`)).status).toBe(404);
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
    const days = Array.from({ length: 17 }, (_, i) => ({
      date: addDays(today, i - 16),
      resting_hr: i >= 15 ? 60 : 50,
      hrv_ms: i >= 15 ? 40 : 60,
      sleep_minutes: 420,
    }));
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days })).status).toBe(403);
    await call(u, "POST", "/v1/me/consents", { scope: "health_sync", policy_version: "2026-11" });
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days: [{ date: addDays(today, 3) }] })).status).toBe(422);
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days: [{ date: today, hrv_ms: 1 }] })).status).toBe(400);
    const up = await call(u, "PUT", "/v1/me/daily-metrics", { days });
    expect(up.status).toBe(200);
    expect(up.body.stored).toBe(17);
    // A second upload before the worker runs reuses the queued job.
    expect((await call(u, "PUT", "/v1/me/daily-metrics", { days })).body.job_id).toBe(up.body.job_id);
    runWorker();
    expect((await call(u, "GET", `/v1/jobs/${up.body.job_id}`)).body.status).toBe("succeeded");

    const t = await call(u, "GET", `/v1/today?date=${today}`);
    expect(t.body.readiness).toMatchObject({ date: today, status: "red", hrv_vs_baseline_pct: -31.6, resting_hr_vs_baseline_bpm: 9.4 });
    const state = await call(u, "GET", "/v1/me/athlete-state");
    expect(state.body).toMatchObject({ date: today, readiness: "red", low_recovery_days_14d: 2, plan_id: planId });
    const audit = await db.query("select count(*)::int as n from ops.audit_log where subject_user_id = $1 and actor_type = 'engine'", [u.id]);
    expect(audit.rows[0].n).toBeGreaterThan(0);

    // Turning sharing off deletes the uploads, the readiness built on them
    // and the readings copied into suggestions and events.
    const evidence = JSON.stringify({ hrv_vs_baseline_pct: -30, rhr_vs_baseline_bpm: 8.6, sleep_minutes: 300, pain_flags_14d: 1 });
    await db.query("insert into ops.outbox (aggregate, aggregate_id, event_type, payload) values ('suggestion', gen_random_uuid(), 'suggestion.created', jsonb_build_object('user_id', $1::text, 'evidence', $2::jsonb))", [u.id, evidence]);
    await db.query("update engine.suggestions set evidence = evidence || $2::jsonb where user_id = $1", [u.id, evidence]);
    expect((await call(u, "DELETE", "/v1/me/consents/health_sync")).status).toBe(204);
    const left = await db.query("select count(*)::int as n from metrics.daily_metrics where user_id = $1", [u.id]);
    expect(left.rows[0].n).toBe(0);
    const copies = await db.query(
      `select payload -> 'evidence' as e from ops.outbox where payload ->> 'user_id' = $1::text and payload ? 'evidence'
       union all select evidence from engine.suggestions where user_id = $1::uuid`, [u.id]);
    expect(copies.rows.length).toBeGreaterThan(0);
    for (const { e } of copies.rows) {
      expect(e.pain_flags_14d).toBe(1);
      expect(Object.keys(e)).not.toEqual(expect.arrayContaining(["hrv_vs_baseline_pct"]));
      expect(e.sleep_minutes ?? e.rhr_vs_baseline_bpm).toBeUndefined();
    }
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

  it("eases today's session once when the athlete asks", async () => {
    const u = await newUser();
    const planId = await generatedPlan(u);
    await call(u, "POST", `/v1/plans/${planId}/accept`);
    const { rows: planned } = await db.query(
      "select id, target_minutes from plans.sessions where plan_id = $1 and status = 'planned' and target_minutes >= 40 and type <> 'rest' order by scheduled_on limit 2",
      [planId]);
    const [now, later] = planned as [{ id: string; target_minutes: number }, { id: string }];
    await db.query("update plans.sessions set scheduled_on = $2, target_rpe = 8 where id = $1", [now.id, today]);
    await db.query("update plans.sessions set scheduled_on = $2 where id = $1", [later.id, addDays(today, 9)]);

    expect((await call(await newUser(), "POST", `/v1/sessions/${now.id}/ease`)).status).toBe(404);
    expect((await call(u, "POST", `/v1/sessions/${later.id}/ease`)).status).toBe(409);

    const eased = await call(u, "POST", `/v1/sessions/${now.id}/ease`);
    expect(eased.status).toBe(202);
    expect(eased.body.suggestion).toMatchObject({ rule_id: "ME-ease", scope: "today", status: "applying", evidence: {} });
    // A second tap is the same change, not a second cut.
    expect((await call(u, "POST", `/v1/sessions/${now.id}/ease`)).body.job_id).toBe(eased.body.job_id);
    runWorker();
    expect((await call(u, "POST", `/v1/sessions/${now.id}/ease`)).body.job_id).toBe(eased.body.job_id);
    expect((await call(u, "GET", `/v1/jobs/${eased.body.job_id}`)).body.status).toBe("succeeded");
    const { rows } = await db.query("select target_minutes, target_rpe from plans.sessions where id = $1", [now.id]);
    expect(rows[0]).toEqual({ target_minutes: Math.round((now.target_minutes * 0.8) / 5) * 5, target_rpe: 6 });
    // It never asks for a decision.
    expect((await call(u, "GET", "/v1/suggestions")).body.suggestions).toEqual([]);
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
       values ($1, $2, $3, 'safety', 'program', 'weekly', 'Lower the load', 'A big jump in training', $4, $5, 'test', 1,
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

  it("gives everyone a drawn-avatar seed that Shuffle can change", async () => {
    const u = await newUser();
    const other = await newUser();
    const seed = (await call(u, "GET", "/v1/me")).body.avatar_seed;
    expect(Number.isInteger(seed) && seed >= 0).toBe(true);
    expect((await call(other, "GET", "/v1/me")).body.avatar_seed).not.toBe(seed);
    expect((await call(u, "PATCH", "/v1/me", { avatar_seed: 42 })).body.avatar_seed).toBe(42);
    expect((await call(u, "PATCH", "/v1/me", { avatar_seed: -1 })).status).toBe(400);
    expect((await call(u, "PATCH", "/v1/me", { avatar_seed: 1.5 })).status).toBe(400);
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
    const events = await db.query(
      "select event_type from ops.outbox where payload::text like '%' || $1 || '%' or aggregate_id in ($1::uuid, $2::uuid)",
      [u.id, planId],
    );
    expect(events.rows).toEqual([]);
    expect((await call(bystander, "GET", "/v1/me")).body.display_name).toBe("Still here");
  });
});

describe("health answers and the export", () => {
  const KEY = "ab".repeat(32);
  const answers = { constraints: { avoid_body_areas: ["knee"], intensity_cap: 7 }, athlete: { age: 34, weight_kg: 71 } };

  it("encrypts health answers, reads them in both languages and drops the job's copy", async () => {
    process.env.HEALTH_DATA_KEY = KEY;
    try {
      const u = await newUser();
      await call(u, "POST", "/v1/me/consents", { scope: "health_data", policy_version: "v1" });
      const created = await call(u, "POST", "/v1/plans", planBody(answers));
      const queued = (await db.query("select payload::text as p from ops.jobs where id = $1", [created.body.job_id])).rows[0].p;
      expect(queued).toContain("health_enc");
      expect(queued).not.toMatch(/knee|athlete/);
      runWorker();
      const { rows } = await db.query("select id, request from plans.plans where user_id = $1", [u.id]);
      expect(rows).toHaveLength(1);
      expect(Object.keys(rows[0].request)).toEqual(expect.not.arrayContaining(["athlete", "constraints"]));
      expect(openRequest(rows[0].request, u.id)).toMatchObject(answers);
      // Another person's id doesn't open it.
      expect(() => openRequest(rows[0].request, randomUUID())).toThrow();
      await db.query("select ops.purge_expired()");
      const job = (await db.query("select payload from ops.jobs where id = $1", [created.body.job_id])).rows[0].payload;
      expect(Object.keys(job).sort()).toEqual(["goal_id", "name"]);

      // What the person downloads is readable, and only theirs.
      await call(u, "POST", "/v1/logs", { completed_at: new Date().toISOString(), status: "completed", kind: "run",
        duration_minutes: 30, notes: "mine", block_results: [{ distance_m: 1000, duration_s: 300 }] }, { "idempotency-key": "k1" });
      const mine = await call(u, "GET", "/v1/me/export");
      expect(mine.status).toBe(200);
      expect(mine.body.plans[0].answers).toMatchObject(answers);
      expect(mine.body.plans[0].phases.length).toBeGreaterThan(0);
      expect(mine.body.workouts).toEqual([expect.objectContaining({ notes: "mine", block_results: [expect.objectContaining({ distance_m: 1000 })] })]);
      expect(mine.body.consents).toEqual([expect.objectContaining({ scope: "health_data" })]);
      const other = await newUser();
      const theirs = (await call(other, "GET", "/v1/me/export")).body;
      expect([theirs.plans, theirs.workouts, theirs.consents]).toEqual([[], [], []]);
      expect(theirs.account.id).toBe(other.id);
    } finally {
      delete process.env.HEALTH_DATA_KEY;
    }
  });

  it("serves the policies without signing in", async () => {
    const page = await createApp({ db, verify: supabaseVerifier({ jwtSecret: SECRET }) }).request("/privacy");
    expect(page.status).toBe(200);
    expect(await page.text()).toContain('href="/health-privacy"');
    expect((await app.request("/health-privacy")).headers.get("content-type")).toContain("text/html");
    // The contact address is a setting of the server.
    process.env.CONTACT_EMAIL = "privacy@example.com";
    try {
      const own = createApp({ db, verify: supabaseVerifier({ jwtSecret: SECRET }) });
      for (const path of ["/privacy", "/health-privacy"]) {
        expect(await (await own.request(path)).text()).toContain('href="mailto:privacy@example.com"');
      }
    } finally {
      delete process.env.CONTACT_EMAIL;
    }
  });
});

describe("leaving a guest behind", () => {
  it("deletes it after 30 days, unless it is used again", async () => {
    const left = await newUser();
    const back = await newUser();
    const signedUp = await newUser();
    await db.query("update identity.users set is_guest = false where id = $1", [signedUp.id]);
    for (const u of [left, back, signedUp]) expect((await call(u, "POST", "/v1/me/leave-guest")).status).toBe(204);
    const marked = async (id: string) =>
      (await db.query("select left_at is not null as m from identity.users where id = $1", [id])).rows[0]?.m;
    expect([await marked(left.id), await marked(signedUp.id)]).toEqual([true, false]);
    await db.query("select ops.purge_expired()");
    expect(await marked(left.id)).toBe(true); // not yet

    await db.query("update identity.users set left_at = now() - interval '31 days' where left_at is not null");
    expect((await call(back, "GET", "/v1/me")).status).toBe(200);
    await db.query("select ops.purge_expired()");
    expect(await marked(left.id)).toBeUndefined();
    expect(await marked(back.id)).toBe(false);
    expect(await marked(signedUp.id)).toBe(false);
  });
});

describe("Sign in with Apple revocation", () => {
  it("revokes only the linked Apple Account and never blocks deletion", async () => {
    const { exportPKCS8, generateKeyPair, decodeProtectedHeader, decodeJwt } = await import("jose");
    const { privateKey } = await generateKeyPair("ES256", { extractable: true });
    const sent: { url: string; form: URLSearchParams }[] = [];
    let down = false;
    const apple = (async (url: string, init: RequestInit) => {
      const form = new URLSearchParams(init.body as string);
      sent.push({ url, form });
      if (down) return new Response("{}", { status: 500 });
      if (url.endsWith("/auth/token")) {
        const id_token = await new SignJWT({}).setProtectedHeader({ alg: "HS256" }).setSubject(form.get("code")!)
          .sign(new TextEncoder().encode(SECRET));
        return Response.json({ refresh_token: "r-1", id_token });
      }
      return new Response(null, { status: 200 });
    }) as unknown as typeof fetch;
    const revokeApple = appleRevoker({ key: await exportPKCS8(privateKey), keyId: "KEY1234567", teamId: "TEAM123456", clientId: "app.test", fetch: apple });
    const withApple = createApp({ db, verify: supabaseVerifier({ jwtSecret: SECRET }), revokeApple });
    const u = await newUser();
    await db.query("insert into identity.auth_identities (user_id, provider, provider_subject) values ($1, 'apple', $2)", [u.id, `apple-${u.id}`]);
    const revoke = async (code: string) => {
      const res = await withApple.request("/v1/me/revoke-apple", {
        method: "POST",
        headers: { authorization: `Bearer ${u.token}`, "content-type": "application/json" },
        body: JSON.stringify({ authorization_code: code }),
      });
      return [res.status, ((await res.json()) as { revoked: boolean }).revoked];
    };

    expect(await revoke("someone-else")).toEqual([200, false]);
    expect(sent.map((s) => s.url)).toEqual(["https://appleid.apple.com/auth/token"]);
    expect(await revoke(`apple-${u.id}`)).toEqual([200, true]);
    const last = sent.at(-1)!;
    expect(last.url).toBe("https://appleid.apple.com/auth/revoke");
    expect(last.form.get("token")).toBe("r-1");
    expect(decodeProtectedHeader(last.form.get("client_secret")!)).toMatchObject({ alg: "ES256", kid: "KEY1234567" });
    expect(decodeJwt(last.form.get("client_secret")!)).toMatchObject({ iss: "TEAM123456", sub: "app.test", aud: "https://appleid.apple.com" });
    down = true;
    expect(await revoke(`apple-${u.id}`)).toEqual([200, false]);

    // Not set up: the app is told, and nothing is sent.
    expect((await call(u, "GET", "/v1/me")).body.apple_revocation).toBe(false);
    expect((await call(u, "POST", "/v1/me/revoke-apple", { authorization_code: "x" })).body).toEqual({ revoked: false });
    expect(appleRevoker({ key: "k" })).toBeUndefined();
  });
});

describe("social", () => {
  /** A signed-up person (not a guest) with a name and a unique tag. */
  async function member(name: string) {
    const u = await newUser();
    const tag = `${name.toLowerCase().replace(/\W/g, "")}_${u.id.slice(0, 6)}`;
    await db.query("update identity.users set is_guest = false where id = $1", [u.id]);
    await db.query("update profile.profiles set display_name = $2, username = $3 where user_id = $1", [u.id, name, tag]);
    return { ...u, tag, name };
  }
  type Member = Awaited<ReturnType<typeof member>>;

  async function workout(u: User, over: Record<string, unknown> = {}) {
    const res = await call(u, "POST", "/v1/logs", {
      completed_at: new Date().toISOString(), status: "completed", kind: "run", duration_minutes: 35, rpe: 8,
      avg_hr: 171, distance_m: 6000, pain_flag: true, notes: "knee felt off", ...over,
    }, { "idempotency-key": randomUUID() });
    expect(res.status).toBe(201);
    return res.body.id as string;
  }

  async function follow(a: Member, b: Member) {
    const res = await call(a, "POST", `/v1/users/${b.id}/follow`);
    expect(res.status).toBe(200);
    if (res.body.following === "pending") {
      expect((await call(b, "POST", `/v1/me/follow-requests/${a.id}/accept`)).status).toBe(200);
    }
  }

  async function phone(u: User) {
    const token = randomUUID().replace(/-/g, "").repeat(2);
    expect((await call(u, "PUT", "/v1/me/push-token", { token, environment: "sandbox", timezone: "UTC" })).status).toBe(204);
  }

  const pushes = async (u: User) =>
    (await db.query("select ref, title, body, data from notify.messages where user_id = $1 and kind = 'social' order by created_at", [u.id])).rows;

  it("keeps Apple Health imports from followers until they are shared", async () => {
    const owner = await member("Iris Import");
    const fan = await member("Finn Fan");
    await follow(fan, owner);
    await phone(fan);
    const feed = async (u: User) => (await call(u, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id);
    const sees = async (id: string) =>
      (await call(owner, "GET", "/v1/logs")).body.logs.find((l: { id: string }) => l.id === id).followers_see;

    const typed = await workout(owner);
    const imported = await workout(owner, { source: "healthkit" });
    expect(await feed(fan)).toEqual([typed]);
    expect((await feed(owner)).sort()).toEqual([typed, imported].sort());
    expect((await pushes(fan)).map((p) => p.ref)).toEqual([`workout:${typed}`]);
    expect([await sees(typed), await sees(imported)]).toEqual([true, false]);
    // Nor through the profile, or by reacting to its id.
    expect((await call(fan, "GET", `/v1/users/${owner.id}`)).body.workouts.map((w: { id: string }) => w.id)).toEqual([typed]);
    expect((await call(fan, "PUT", `/v1/workouts/${imported}/reaction`, { emoji: "fire" })).status).toBe(404);

    // One at a time, both ways. Hiding takes the push back too.
    expect((await call(owner, "PATCH", `/v1/logs/${imported}`, { share_with_followers: true })).body.followers_see).toBe(true);
    expect((await call(owner, "PATCH", `/v1/logs/${typed}`, { share_with_followers: false })).body.followers_see).toBe(false);
    expect(await feed(fan)).toEqual([imported]);
    expect(await pushes(fan)).toEqual([]);

    // Or all imports, with the setting. A hidden workout stays hidden.
    const second = await workout(owner, { source: "healthkit" });
    expect(await feed(fan)).toEqual([imported]);
    expect((await call(owner, "PATCH", "/v1/me", { privacy: { imports: "friends" } })).status).toBe(200);
    expect((await feed(fan)).sort()).toEqual([imported, second].sort());
    // Sharing no workouts at all wins over everything.
    await call(owner, "PATCH", "/v1/me", { privacy: { workouts: "nobody" } });
    expect(await feed(fan)).toEqual([]);
    expect(await sees(imported)).toBe(false);
  });

  it("deletes a workout for good, and an import doesn't come back", async () => {
    const owner = await member("Dora Delete");
    const fan = await member("Fay Fan");
    await follow(fan, owner);
    await phone(fan);
    const body = { completed_at: new Date().toISOString(), status: "completed", kind: "run", duration_minutes: 30 };
    const key = { "idempotency-key": "hk-1234" };
    const id = (await call(owner, "POST", "/v1/logs", body, key)).body.id;
    await call(fan, "PUT", `/v1/workouts/${id}/reaction`, { emoji: "fire" });
    expect((await pushes(fan)).length).toBe(1);

    expect((await call(fan, "DELETE", `/v1/logs/${id}`)).status).toBe(404);
    expect((await call(owner, "DELETE", `/v1/logs/${id}`)).status).toBe(204);
    expect((await call(owner, "DELETE", `/v1/logs/${id}`)).status).toBe(404);
    expect((await call(owner, "GET", "/v1/logs")).body.logs).toEqual([]);
    expect((await call(fan, "GET", "/v1/feed")).body.items).toEqual([]);
    expect(await pushes(fan)).toEqual([]);
    expect((await db.query("select 1 from ops.outbox where aggregate_id = $1", [id])).rowCount).toBe(0);
    expect((await call(owner, "POST", "/v1/logs", body, key)).status).toBe(204);
    expect((await call(owner, "GET", "/v1/logs")).body.logs).toEqual([]);
  });

  it("starts under-18s private, once, and records the choice of visibility", async () => {
    const teen = await member("Tess Teen");
    const me = async () => (await call(teen, "GET", "/v1/me")).body;
    expect(await me()).toMatchObject({ is_private: false, visibility_chosen: false });
    await call(teen, "PATCH", "/v1/me", { is_private: false });
    expect(await me()).toMatchObject({ is_private: false, visibility_chosen: true });

    await call(teen, "POST", "/v1/me/consents", { scope: "health_data", policy_version: "v1" });
    expect((await call(teen, "POST", "/v1/plans", planBody({ athlete: { age: 18 } }))).status).toBe(202);
    expect((await me()).is_private).toBe(false);
    expect((await call(teen, "POST", "/v1/plans", planBody({ athlete: { age: 16 } }))).status).toBe(202);
    expect((await me()).is_private).toBe(true);
    // Their own later choice stays.
    await call(teen, "PATCH", "/v1/me", { is_private: false });
    await call(teen, "POST", "/v1/plans", planBody({ athlete: { age: 16 } }));
    expect((await me()).is_private).toBe(false);
  });

  it("keeps guests out of search, follows and the feed", async () => {
    const guest = await newUser();
    const alex = await member("Alex Guest");
    for (const [m, p] of [["GET", "/v1/users/search?q=alex"], ["GET", "/v1/feed"], ["POST", `/v1/users/${alex.id}/follow`]] as const) {
      const res = await call(guest, m, p);
      expect([p, res.status, res.body.error.code]).toEqual([p, 403, "sign_up_required"]);
    }
    // Guests never show up in search either.
    await db.query("update profile.profiles set display_name = 'Zelda Hidden' where user_id = $1", [guest.id]);
    expect((await call(alex, "GET", "/v1/users/search?q=zelda")).body.people).toEqual([]);
  });

  it("finds people by the name they signed in with, without a username", async () => {
    const me = await member("Searcher Two");
    // Direct Apple/Google sign-in: the name lands in the auth metadata only.
    const id = randomUUID();
    await db.query(
      `insert into auth.users (id, is_anonymous, raw_user_meta_data) values ($1, false, '{"full_name": "Priya Wombat"}')`,
      [id],
    );
    const found = (await call(me, "GET", "/v1/users/search?q=womb")).body.people;
    expect(found).toEqual([expect.objectContaining({ id, display_name: "Priya Wombat", username: null })]);
    const p = await db.query("select name_source from profile.profiles where user_id = $1", [id]);
    expect(p.rows[0].name_source).toBe("provider");

    // A guest linking Apple later gets the name too; a name they chose stays.
    const guest = await newUser();
    await db.query("update auth.users set is_anonymous = false, raw_user_meta_data = '{\"name\": \"Theo Numbat\"}' where id = $1", [guest.id]);
    expect((await call(me, "GET", "/v1/users/search?q=numbat")).body.people.map((x: { id: string }) => x.id)).toEqual([guest.id]);
    await db.query("update profile.profiles set display_name = 'Coach T' where user_id = $1", [guest.id]);
    await db.query(`update auth.users set raw_user_meta_data = '{"full_name": "Theo N"}' where id = $1`, [guest.id]);
    expect((await call(guest, "GET", "/v1/me")).body.display_name).toBe("Coach T");
  });

  it("finds people by @username or any word of their name, never yourself", async () => {
    const me = await member("Searcher One");
    const sam = await member("Samira Quokka");
    const byName = (await call(me, "GET", "/v1/users/search?q=QUOK")).body.people;
    expect(byName.map((p: { id: string }) => p.id)).toContain(sam.id);
    const byTag = (await call(me, "GET", `/v1/users/search?q=@${sam.tag}`)).body.people;
    expect(byTag[0]).toMatchObject({ id: sam.id, username: sam.tag, display_name: "Samira Quokka", is_private: false, following: "none", follows_me: "none" });
    expect(byTag[0]).not.toHaveProperty("email");
    expect((await call(me, "GET", "/v1/users/search?q=Searcher")).body.people.map((p: { id: string }) => p.id)).not.toContain(me.id);
    expect((await call(me, "GET", "/v1/users/search?q=a")).status).toBe(400);
    // LIKE wildcards are plain text.
    expect((await call(me, "GET", "/v1/users/search?q=%25%25")).body.people).toEqual([]);
  });

  it("asks a private account to approve, then shows their workouts without anything private", async () => {
    const fan = await member("Fan Private");
    const star = await member("Star Private");
    expect((await call(star, "PATCH", "/v1/me", { is_private: true })).body.is_private).toBe(true);
    await phone(star);
    await phone(fan);
    const logId = await workout(star);

    const asked = await call(fan, "POST", `/v1/users/${star.id}/follow`);
    expect(asked.body.following).toBe("pending");
    // Not yet: their profile shows the card only, and the feed has nothing.
    const before = (await call(fan, "GET", `/v1/users/${star.id}`)).body;
    expect(before).toMatchObject({ following: "pending", workouts: null, goal: null, visible: { workouts: false } });
    expect((await call(fan, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id)).not.toContain(logId);
    expect((await call(fan, "POST", `/v1/workouts/${logId}/kudos`)).status).toBe(404);

    const requests = (await call(star, "GET", "/v1/me/follow-requests")).body.people;
    expect(requests.map((p: { id: string }) => p.id)).toEqual([fan.id]);
    expect((await pushes(star))[0]).toMatchObject({ title: "New follow request", body: "Fan Private wants to follow you", data: { screen: "requests", user_id: fan.id } });
    expect((await call(star, "POST", `/v1/me/follow-requests/${fan.id}/accept`)).body.follows_me).toBe("accepted");
    expect((await pushes(fan))[0]).toMatchObject({ title: "Request accepted" });

    const feed = (await call(fan, "GET", "/v1/feed")).body;
    const item = feed.items.find((i: { id: string }) => i.id === logId);
    expect(item).toMatchObject({ kind: "run", duration_minutes: 35, distance_m: 6000, kudos_count: 0, kudos_by_me: false, user: { id: star.id, display_name: "Star Private" } });
    for (const secret of ["rpe", "avg_hr", "pain_flag", "notes", "load", "user_id"]) expect(item).not.toHaveProperty(secret);
    const profile = (await call(fan, "GET", `/v1/users/${star.id}`)).body;
    expect(profile).toMatchObject({ following: "accepted", followers_count: 1, visible: { workouts: true } });
    expect(profile.workouts[0]).not.toHaveProperty("rpe");

    // Kudos: one each, a push to the owner, and not on your own workout.
    expect((await call(fan, "POST", `/v1/workouts/${logId}/kudos`)).body).toEqual({ kudos_count: 1, kudos_by_me: true });
    expect((await call(fan, "POST", `/v1/workouts/${logId}/kudos`)).body.kudos_count).toBe(1);
    expect((await pushes(star)).filter((p) => p.ref.startsWith("kudos:"))).toMatchObject([{ title: "Fan Private reacted 👏" }]);
    expect((await call(star, "POST", `/v1/workouts/${logId}/kudos`)).status).toBe(422);
    expect((await call(star, "GET", "/v1/feed")).body.items.find((i: { id: string }) => i.id === logId).kudos_count).toBe(1);
    expect((await call(fan, "DELETE", `/v1/workouts/${logId}/kudos`)).body).toEqual({ kudos_count: 0, kudos_by_me: false });

    // Unfollowing takes the workouts away again.
    expect((await call(fan, "DELETE", `/v1/users/${star.id}/follow`)).status).toBe(204);
    expect((await call(fan, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id)).not.toContain(logId);
  });

  it("follows a public account at once, and respects 'nobody' for workouts", async () => {
    const a = await member("Avery Public");
    const b = await member("Blake Public");
    expect((await call(b, "GET", "/v1/me")).body.is_private).toBe(false);
    const me = await call(b, "PATCH", "/v1/me", { is_private: false, privacy: { workouts: "nobody" } });
    expect(me.status).toBe(200);
    expect(me.body).toMatchObject({ is_private: false, privacy: { goal: "friends", workouts: "nobody" } });
    expect((await call(b, "PATCH", "/v1/me", { privacy: { workouts: "everyone" } })).status).toBe(400);
    expect((await call(b, "PATCH", "/v1/me", { privacy: { health: "friends" } })).status).toBe(400);

    expect((await call(a, "POST", `/v1/users/${b.id}/follow`)).body.following).toBe("accepted");
    const logId = await workout(b);
    expect((await call(a, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id)).not.toContain(logId);
    expect((await call(a, "GET", `/v1/users/${b.id}`)).body).toMatchObject({ workouts: null, visible: { workouts: false, goal: true } });
    await call(b, "PATCH", "/v1/me", { privacy: { workouts: "friends" } });
    expect((await call(a, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id)).toContain(logId);
    // Your own workouts are in your feed; skipped ones are not.
    const skipped = await workout(b, { status: "skipped", duration_minutes: undefined });
    const own = (await call(b, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id);
    expect(own).toContain(logId);
    expect(own).not.toContain(skipped);
  });

  it("accepts waiting follow requests when an account goes public", async () => {
    const fan = await member("Fan Waiting");
    const star = await member("Star Opens");
    await call(star, "PATCH", "/v1/me", { is_private: true });
    expect((await call(fan, "POST", `/v1/users/${star.id}/follow`)).body.following).toBe("pending");
    await call(star, "PATCH", "/v1/me", { is_private: false });
    expect((await call(star, "GET", "/v1/me/follow-requests")).body.people).toEqual([]);
    expect((await call(fan, "GET", `/v1/users/${star.id}`)).body.following).toBe("accepted");
  });

  it("lists followers, following and partners, and removes a follower", async () => {
    const a = await member("Ana Lists");
    const b = await member("Ben Lists");
    await follow(a, b);
    expect((await call(a, "GET", "/v1/me/partners")).body.people).toEqual([]);
    await follow(b, a);
    expect((await call(a, "GET", "/v1/me/partners")).body.people.map((p: { id: string }) => p.id)).toEqual([b.id]);
    expect((await call(a, "GET", "/v1/me/followers")).body.people.map((p: { id: string }) => p.id)).toEqual([b.id]);
    expect((await call(a, "GET", "/v1/me/following")).body.people.map((p: { id: string }) => p.id)).toEqual([b.id]);
    expect((await call(a, "DELETE", `/v1/me/followers/${b.id}`)).status).toBe(204);
    expect((await call(a, "GET", "/v1/me/followers")).body.people).toEqual([]);
    expect((await call(b, "GET", "/v1/me/following")).body.people).toEqual([]);
  });

  it("blocks both ways: hidden from search, profile, feed and invites", async () => {
    const a = await member("Casey Blocker");
    const b = await member("Drew Blocked");
    await follow(a, b);
    await follow(b, a);
    const startsAt = new Date(Date.now() + 2 * 86400_000).toISOString();
    const inv = await call(b, "POST", "/v1/train-invites", { partner_id: a.id, starts_at: startsAt });
    expect(inv.status).toBe(201);

    expect((await call(a, "POST", `/v1/users/${b.id}/block`)).status).toBe(204);
    expect((await call(b, "GET", "/v1/users/search?q=Casey")).body.people.map((p: { id: string }) => p.id)).not.toContain(a.id);
    expect((await call(a, "GET", "/v1/users/search?q=Drew")).body.people.map((p: { id: string }) => p.id)).not.toContain(b.id);
    expect((await call(b, "GET", `/v1/users/${a.id}`)).status).toBe(404);
    expect((await call(b, "POST", `/v1/users/${a.id}/follow`)).status).toBe(404);
    expect((await call(a, "GET", "/v1/me/following")).body.people).toEqual([]);
    expect((await call(b, "GET", "/v1/train-invites")).body.invites).toEqual([]);
    expect((await db.query("select status from social.train_invites where id = $1", [inv.body.id])).rows[0].status).toBe("cancelled");
    expect((await call(a, "GET", "/v1/me/blocks")).body.people.map((p: { id: string }) => p.id)).toEqual([b.id]);

    expect((await call(a, "DELETE", `/v1/users/${b.id}/block`)).status).toBe(204);
    expect((await call(b, "GET", `/v1/users/${a.id}`)).status).toBe(200);
    // Follows don't come back by themselves.
    expect((await call(b, "GET", `/v1/users/${a.id}`)).body.following).toBe("none");
  });

  it("reports a person for review", async () => {
    const a = await member("Eli Reporter");
    const b = await member("Fin Reported");
    expect((await call(a, "POST", `/v1/users/${b.id}/report`, { reason: "spam", details: "Ads in name" })).status).toBe(201);
    expect((await call(a, "POST", `/v1/users/${b.id}/report`, { reason: "rude" })).status).toBe(400);
    expect((await call(a, "POST", `/v1/users/${a.id}/report`, { reason: "spam" })).status).toBe(422);
    const rows = await db.query("select reason, details, status from social.reports where reporter_id = $1", [a.id]);
    expect(rows.rows).toEqual([{ reason: "spam", details: "Ads in name", status: "open" }]);
  });

  it("invites a training partner, who accepts; others can't see or answer it", async () => {
    const host = await member("Gia Host");
    const partner = await member("Hal Partner");
    const stranger = await member("Ivy Stranger");
    await phone(partner);
    await phone(host);
    const startsAt = new Date(Date.now() + 3 * 86400_000).toISOString();
    const body = { partner_id: partner.id, starts_at: startsAt, title: "Sled and run", place: "Gym on 5th" };

    await follow(host, partner);
    const oneWay = await call(host, "POST", "/v1/train-invites", body);
    expect([oneWay.status, oneWay.body.error.code]).toEqual([403, "not_partners"]);
    await follow(partner, host);
    expect((await call(host, "POST", "/v1/train-invites", { ...body, starts_at: "2020-01-01T10:00:00Z" })).status).toBe(422);
    expect((await call(host, "POST", "/v1/train-invites", { ...body, session_id: randomUUID() })).status).toBe(404);

    const created = await call(host, "POST", "/v1/train-invites", body);
    expect(created.status).toBe(201);
    expect(created.body).toMatchObject({ title: "Sled and run", place: "Gym on 5th", status: "pending", role: "host", with: { id: partner.id } });
    const id = created.body.id;
    expect((await pushes(partner)).at(-1)).toMatchObject({ title: "Train together?", data: { screen: "invite", invite_id: id } });

    const theirs = (await call(partner, "GET", "/v1/train-invites")).body.invites;
    expect(theirs).toHaveLength(1);
    expect(theirs[0]).toMatchObject({ id, role: "partner", with: { id: host.id } });
    expect((await call(stranger, "POST", `/v1/train-invites/${id}/accept`)).status).toBe(404);
    expect((await call(host, "POST", `/v1/train-invites/${id}/accept`)).status).toBe(409);

    expect((await call(partner, "POST", `/v1/train-invites/${id}/accept`)).body.status).toBe("accepted");
    expect((await pushes(host)).at(-1)).toMatchObject({ title: "Hal Partner is in" });
    expect((await call(partner, "POST", `/v1/train-invites/${id}/decline`)).status).toBe(409);
    expect((await call(host, "GET", "/v1/train-invites")).body.invites[0].status).toBe("accepted");
    // Either side can call it off.
    expect((await call(partner, "POST", `/v1/train-invites/${id}/cancel`)).body.status).toBe("cancelled");
    expect((await call(host, "GET", "/v1/train-invites")).body.invites).toEqual([]);
  });

  it("holds social pushes until 8 AM when it is quiet hours for the person", async () => {
    const a = await member("Jo Night");
    const b = await member("Kai Night");
    const token = randomUUID().replace(/-/g, "").repeat(2);
    // A zone where it is now between 9 PM and 8 AM.
    const zones = ["Pacific/Kiritimati", "Asia/Tokyo", "Europe/London", "America/New_York", "Pacific/Honolulu", "Asia/Kolkata", "Pacific/Pago_Pago"];
    const quiet = zones.find((z) => {
      const h = Number(new Intl.DateTimeFormat("en-US", { timeZone: z, hour: "numeric", hourCycle: "h23" }).format(new Date()));
      return h >= 21 || h < 8;
    })!;
    await call(b, "PUT", "/v1/me/push-token", { token, environment: "sandbox", timezone: quiet });
    await call(a, "POST", `/v1/users/${b.id}/follow`);
    const { rows } = await db.query("select send_after > now() + interval '1 minute' as later from notify.messages where user_id = $1", [b.id]);
    expect(rows[0].later).toBe(true);
  });

  it("tells followers when someone finishes a workout, unless they muted them", async () => {
    const runner = await member("Rae Runner");
    const fan = await member("Fin Fan");
    const quiet = await member("Quinn Quiet");
    const metric = await member("Mia Metric");
    const nophone = await member("Ned Nophone");
    for (const f of [fan, quiet, metric, nophone]) await follow(f, runner);
    for (const f of [fan, quiet, metric]) await phone(f);
    await call(metric, "PATCH", "/v1/me", { units: "metric" });

    const muted = await call(quiet, "PUT", `/v1/users/${runner.id}/mute`);
    expect(muted.body).toMatchObject({ id: runner.id, muted: true });
    expect((await call(quiet, "GET", "/v1/me/following")).body.people[0]).toMatchObject({ id: runner.id, muted: true });
    expect((await call(quiet, "PUT", `/v1/users/${quiet.id}/mute`)).status).toBe(422);

    const logId = await workout(runner, { duration_minutes: 42, distance_m: 8047 });
    const [note] = await pushes(fan);
    expect(note).toEqual({
      ref: `workout:${logId}`, title: "Rae Runner finished a workout", body: "Run · 42 min · 5.0 mi",
      data: { screen: "feed", log_id: logId, user_id: runner.id },
    });
    expect((await pushes(metric))[0].body).toBe("Run · 42 min · 8.0 km");
    expect(await pushes(quiet)).toEqual([]);
    for (const secret of ["171", "knee", "8 RPE"]) expect(JSON.stringify(note)).not.toContain(secret);

    // Old workouts, rest days and skipped sessions don't count.
    await workout(runner, { completed_at: new Date(Date.now() - 13 * 3600_000).toISOString() });
    await workout(runner, { status: "skipped", duration_minutes: undefined });
    await workout(runner, { kind: "rest" });
    expect(await pushes(fan)).toHaveLength(1);
    // At most two a day from one person.
    await workout(runner);
    await workout(runner);
    expect(await pushes(fan)).toHaveLength(2);

    // Unmuting brings them back; their workouts were in the feed all along.
    expect((await call(quiet, "GET", "/v1/feed")).body.items.map((i: { id: string }) => i.id)).toContain(logId);
    expect((await call(quiet, "DELETE", `/v1/users/${runner.id}/mute`)).body.muted).toBe(false);
    await workout(runner);
    expect(await pushes(quiet)).toHaveLength(1);

    // Hiding workouts from followers stops the pushes too.
    const hidden = await member("Hana Hidden");
    await follow(metric, hidden);
    await call(hidden, "PATCH", "/v1/me", { privacy: { workouts: "nobody" } });
    await workout(hidden);
    expect((await pushes(metric)).filter((p) => p.data.user_id === hidden.id)).toEqual([]);
  });

  it("lets followers react with one emoji each", async () => {
    const owner = await member("Ola Owner");
    const a = await member("Ari Reactor");
    const b = await member("Bo Reactor");
    await follow(a, owner);
    await follow(b, owner);
    await phone(owner);
    const logId = await workout(owner, { session_id: undefined });

    expect((await call(a, "PUT", `/v1/workouts/${logId}/reaction`, { emoji: "fire" })).body)
      .toEqual({ kudos_count: 1, kudos_by_me: true, reactions: [{ emoji: "fire", count: 1 }], my_reaction: "fire" });
    expect((await call(b, "PUT", `/v1/workouts/${logId}/reaction`, { emoji: "fire" })).body.reactions).toEqual([{ emoji: "fire", count: 2 }]);
    // Changing it swaps the emoji and sends no second push.
    const swapped = (await call(a, "PUT", `/v1/workouts/${logId}/reaction`, { emoji: "muscle" })).body;
    expect(swapped).toMatchObject({ kudos_count: 2, my_reaction: "muscle", reactions: [{ emoji: "fire", count: 1 }, { emoji: "muscle", count: 1 }] });
    const sent = (await pushes(owner)).filter((p) => p.ref.startsWith("kudos:"));
    expect(sent.map((p) => p.body).sort()).toEqual(["Ari Reactor reacted 🔥 to your workout", "Bo Reactor reacted 🔥 to your workout"]);
    // Old builds' kudos keep the emoji you picked.
    expect((await call(a, "POST", `/v1/workouts/${logId}/kudos`)).body).toEqual({ kudos_count: 2, kudos_by_me: true });

    expect((await call(a, "PUT", `/v1/workouts/${logId}/reaction`, { emoji: "poop" })).status).toBe(400);
    expect((await call(owner, "PUT", `/v1/workouts/${logId}/reaction`, { emoji: "fire" })).status).toBe(422);
    const mine = (await call(owner, "GET", "/v1/feed")).body.items.find((i: { id: string }) => i.id === logId);
    expect(mine).toMatchObject({ kudos_count: 2, my_reaction: null, reactions: [{ emoji: "fire", count: 1 }, { emoji: "muscle", count: 1 }] });
    expect((await call(a, "DELETE", `/v1/workouts/${logId}/reaction`)).body).toMatchObject({ kudos_count: 1, my_reaction: null });
  });

  it("goes with the account when it is deleted", async () => {
    const a = await member("Lou Leaving");
    const b = await member("Mo Staying");
    await follow(a, b);
    await follow(b, a);
    const logId = await workout(a);
    await call(b, "POST", `/v1/workouts/${logId}/kudos`);
    const theirLog = await workout(b);
    await call(a, "POST", `/v1/workouts/${theirLog}/kudos`);
    await call(a, "PUT", `/v1/users/${b.id}/mute`);
    await call(b, "PUT", `/v1/users/${a.id}/mute`);
    await call(a, "POST", "/v1/train-invites", { partner_id: b.id, starts_at: new Date(Date.now() + 86400_000).toISOString() });
    await call(a, "POST", `/v1/users/${b.id}/report`, { reason: "other" });
    // Pushes on b's side that carry a's name: a reaction, an invite, a follow and a workout.
    for (const [ref, data] of [
      [`kudos:${theirLog}:${a.id}`, { log_id: theirLog }],
      [`follow:${a.id}`, { user_id: a.id }],
      [`workout:${logId}`, { log_id: logId }],
      ["workout:keep", { log_id: theirLog }],
    ] as const) {
      await db.query(
        "insert into notify.messages (user_id, kind, ref, title, body, data) values ($1, 'social', $2, 't', 'b', $3) on conflict do nothing",
        [b.id, ref, JSON.stringify(data)]);
    }
    const invite = await db.query("select id from social.train_invites where host_id = $1", [a.id]);
    await db.query(
      "insert into notify.messages (user_id, kind, ref, title, body, data) values ($1, 'social', $2, 't', 'b', $3) on conflict do nothing",
      [b.id, `invite:${invite.rows[0].id}`, JSON.stringify({ invite_id: invite.rows[0].id })]);
    expect((await call(a, "DELETE", "/v1/me")).status).toBe(204);
    const pushes = await db.query("select ref from notify.messages where user_id = $1", [b.id]);
    expect(pushes.rows).toEqual([{ ref: "workout:keep" }]);
    const left = await db.query(
      `select (select count(*) from social.follows where follower_id = $1 or followee_id = $1)
            + (select count(*) from social.reactions where user_id = $1 or log_id = $2)
            + (select count(*) from social.mutes where user_id = $1 or muted_id = $1)
            + (select count(*) from social.train_invites where host_id = $1 or partner_id = $1)
            + (select count(*) from social.reports where reporter_id = $1 or reported_id = $1) as n`,
      [a.id, logId],
    );
    expect(Number(left.rows[0].n)).toBe(0);
    expect((await call(b, "GET", "/v1/me/followers")).body.people).toEqual([]);
    expect((await call(b, "GET", "/v1/feed")).body.items.find((i: { id: string }) => i.id === theirLog).kudos_count).toBe(0);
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
