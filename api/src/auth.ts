import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from "jose";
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
  let key: Uint8Array | JWTVerifyGetKey;
  if (opts.jwtSecret) {
    key = new TextEncoder().encode(opts.jwtSecret);
  } else if (issuer) {
    key = createRemoteJWKSet(new URL(`${issuer}/.well-known/jwks.json`));
  } else {
    throw new Error("Set SUPABASE_URL (JWKS) or SUPABASE_JWT_SECRET");
  }
  return async (token) => {
    const { payload } = await jwtVerify(token, key as Uint8Array, {
      audience: "authenticated",
      ...(issuer ? { issuer } : {}),
    });
    if (payload.role !== "authenticated" || typeof payload.sub !== "string") {
      throw new Error("not a user token");
    }
    return { sub: payload.sub };
  };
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
    const { rows } = await db.query<{ is_guest: boolean }>(
      "select is_guest from identity.users where id = $1 and deleted_at is null",
      [sub],
    );
    if (!rows[0]) throw new ApiError(401, "unauthorized", "Unknown user");
    c.set("caller", { userId: sub, isGuest: rows[0].is_guest });
    await next();
  };
}
