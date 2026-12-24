import { serve } from "@hono/node-server";
import { createApp } from "./app.js";
import { appleRevoker } from "./apple.js";
import { supabaseVerifier } from "./auth.js";
import { createPool } from "./db.js";
import { workerWaker } from "./worker.js";

const url = process.env.DATABASE_URL;
if (!url) throw new Error("DATABASE_URL is not set");

const db = createPool(url);
// A certificate that doesn't fit must stop this version from starting, so
// Cloud Run keeps the running one.
if (process.env.DATABASE_CA_CERT) await db.query("select 1");

const app = createApp({
  db,
  verify: supabaseVerifier({
    supabaseUrl: process.env.SUPABASE_URL,
    jwtSecret: process.env.SUPABASE_JWT_SECRET,
  }),
  wakeWorker: workerWaker({
    url: process.env.WORKER_URL,
    token: process.env.WORKER_TOKEN,
    queue: process.env.WORKER_QUEUE,
  }),
  revokeApple: appleRevoker({
    key: process.env.APPLE_SIGNIN_KEY,
    keyId: process.env.APPLE_SIGNIN_KEY_ID,
    teamId: process.env.APPLE_TEAM_ID,
    clientId: process.env.APPLE_CLIENT_ID,
  }),
});

const port = Number(process.env.PORT ?? 8080);
serve({ fetch: app.fetch, port }, () => console.log(`core api listening on :${port}`));
