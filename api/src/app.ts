import { Hono } from "hono";
import { requireUser, type Verifier } from "./auth.js";
import type { Db } from "./db.js";
import { ApiError, toResponse } from "./errors.js";
import { logsRoutes } from "./routes/logs.js";
import { meRoutes } from "./routes/me.js";
import { plansRoutes } from "./routes/plans.js";
import { sessionsRoutes } from "./routes/sessions.js";
import { todayRoutes } from "./routes/today.js";
import type { WakeWorker } from "./worker.js";

export function createApp(deps: { db: Db; verify: Verifier; wakeWorker?: WakeWorker }) {
  const app = new Hono();
  app.onError((err, c) => toResponse(err, c));
  app.notFound((c) => c.json({ error: { code: "not_found", message: "No such endpoint" } }, 404));

  app.get("/healthz", async (c) => {
    await deps.db.query("select 1");
    return c.json({ ok: true });
  });

  const v1 = new Hono();
  v1.use("*", requireUser(deps.db, deps.verify));
  // Bodies must be JSON.
  v1.use("*", async (c, next) => {
    if (["POST", "PATCH", "PUT"].includes(c.req.method)) {
      const type = c.req.header("content-type") ?? "";
      const hasBody = Number(c.req.header("content-length") ?? "0") > 0 || c.req.header("transfer-encoding");
      if (hasBody && !type.includes("application/json")) {
        throw new ApiError(400, "invalid_request", "Send JSON (Content-Type: application/json)");
      }
    }
    await next();
  });
  v1.route("/", meRoutes(deps.db));
  v1.route("/", plansRoutes(deps.db, deps.wakeWorker ?? (async () => {})));
  for (const routes of [sessionsRoutes, todayRoutes, logsRoutes]) {
    v1.route("/", routes(deps.db));
  }
  app.route("/v1", v1);
  return app;
}
