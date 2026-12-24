import { createRemoteJWKSet, decodeProtectedHeader, jwtVerify, type JWTVerifyGetKey } from "jose";
import type { MiddlewareHandler } from "hono";
import type { Db } from "./db.js";
import { ApiError } from "./errors.js";

export type Caller = { userId: string; isGuest: boolean };
export type Verifier = (token: string) => Promise<{ sub: string }>;

/**
 * Verifies Supabase access tokens. New Supabase projects sign with
 * asymmetric keys published at /auth/v1/.well-known/jwks.json; a shared
 * HS256 secret is supported for the legacy setup and for tests.
 */
export function supabaseVerifier(opts: { supabaseUrl?: string; jwtSecret?: string }): Verifier {
  const issuer = opts.supabaseUrl ? `${opts.supabaseUrl.replace(/\/$/, "")}/auth/v1` : undefined;
  const secret = opts.jwtSecret ? new TextEncoder().encode(opts.jwtSecret) : undefined;
  const jwks: JWTVerifyGetKey | undefined = issuer
    ? createRemoteJWKSet(new URL(`${issuer}/.well-known/jwks.json`))
    : undefined;
  if (!secret && !jwks) throw new Error("Set SUPABASE_URL (JWKS) or SUPABASE_JWT_SECRET");
  const options = { audience: "authenticated", ...(issuer ? { issuer } : {}) };
  return async (token) => {
    // HS256 tokens are checked with the shared secret, everything else
    // (ES256, RS256) against the project's published signing keys.
    const { alg } = decodeProtectedHeader(token);
    const { payload } = alg === "HS256"
      ? await jwtVerify(token, secret ?? noKey(), { ...options, algorithms: ["HS256"] })
      : await jwtVerify(token, jwks ?? noKey(), { ...options, algorithms: ["ES256", "RS256", "EdDSA"] });
    if (payload.role !== "authenticated" || typeof payload.sub !== "string") {
      throw new Error("not a user token");
    }
    return { sub: payload.sub };
  };
}

function noKey(): never {
  throw new Error("no key configured for this token's algorithm");
}

declare module "hono" {
  interface ContextVariableMap {
    caller: Caller;
  }
}

/** Bearer token -> the caller's identity.users row (made by the auth trigger). */
export function requireUser(db: Db, verify: Verifier): MiddlewareHandler {
  return async (c, next) => {
    const header = c.req.header("authorization") ?? "";
    const token = header.startsWith("Bearer ") ? header.slice(7) : "";
    if (!token) throw new ApiError(401, "unauthorized", "Missing bearer token");
    let sub: string;
    try {
      ({ sub } = await verify(token));
    } catch {
      throw new ApiError(401, "unauthorized", "Invalid or expired token");
    }
    const { rows } = await db.query<{ is_guest: boolean; left: boolean }>(
      "select is_guest, left_at is not null as left from identity.users where id = $1 and deleted_at is null",
      [sub],
    );
    if (!rows[0]) throw new ApiError(401, "unauthorized", "Unknown user");
    // A guest marked as left behind is in use after all: keep it.
    if (rows[0].left) await db.query("update identity.users set left_at = null where id = $1", [sub]);
    c.set("caller", { userId: sub, isGuest: rows[0].is_guest });
    await next();
  };
}
