import type { Context } from "hono";
import { ZodError } from "zod";

/** An error the client is meant to see: {"error": {"code", "message"}}. */
export class ApiError extends Error {
  constructor(
    readonly status: 400 | 401 | 403 | 404 | 409 | 422 | 429 | 500,
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export const notFound = (what: string) => new ApiError(404, "not_found", `${what} not found`);

type PgError = { code?: string; message?: string };

export function toResponse(err: unknown, c: Context) {
  if (err instanceof ApiError) {
    return c.json({ error: { code: err.code, message: err.message } }, err.status);
  }
  if (err instanceof ZodError) {
    const issues = err.issues.map((i) => ({ path: i.path.join("."), message: i.message }));
    return c.json({ error: { code: "invalid_request", message: "Request body is not valid", issues } }, 400);
  }
  const pg = err as PgError;
  // Database rules are the second line of defence; map them to client errors.
  if (pg.code === "23505") return c.json({ error: { code: "conflict", message: "Already exists" } }, 409);
  if (pg.code === "23514" || pg.code === "23502" || pg.code === "22P02") {
    return c.json({ error: { code: "invalid_request", message: "Request breaks a data rule" } }, 422);
  }
  if (pg.code === "P0002") return c.json({ error: { code: "not_found", message: "Not found" } }, 404);
  console.error(err);
  return c.json({ error: { code: "internal", message: "Something went wrong" } }, 500);
}
