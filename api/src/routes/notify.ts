import { Hono } from "hono";
import { z } from "zod";
import type { Db } from "../db.js";

/**
 * Coach notifications: the phone registers its Apple push token so the
 * engine can send coach suggestions, the weekly review and "great work"
 * notes (engine/hyrox_engine/notify.py sends them, with quiet hours).
 */

function isTimeZone(tz: string) {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

const Token = z.string().trim().toLowerCase().regex(/^[0-9a-f]{64,200}$/, "An APNs device token in hex");
const Register = z
  .object({
    token: Token,
    environment: z.enum(["sandbox", "production"]),
    timezone: z.string().trim().min(1).max(64).refine(isTimeZone, "An IANA time zone").default("America/New_York"),
  })
  .strict();

export function notifyRoutes(db: Db) {
  const app = new Hono();

  // Register (or refresh) this phone. A phone that signs in as someone
  // else moves to them, so the last person signed in gets its pushes.
  app.put("/me/push-token", async (c) => {
    const { userId } = c.get("caller");
    const body = Register.parse(await c.req.json());
    await db.query(
      `insert into notify.devices (token, user_id, environment, timezone)
       values ($1, $2, $3, $4)
       on conflict (token) do update set user_id = excluded.user_id, environment = excluded.environment,
         timezone = excluded.timezone, updated_at = now()`,
      [body.token, userId, body.environment, body.timezone],
    );
    return c.body(null, 204);
  });

  // Signing out, or notifications turned off.
  app.delete("/me/push-token/:token", async (c) => {
    const { userId } = c.get("caller");
    const token = Token.parse(c.req.param("token"));
    await db.query("delete from notify.devices where token = $1 and user_id = $2", [token, userId]);
    return c.body(null, 204);
  });

  return app;
}
