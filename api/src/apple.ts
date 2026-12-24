import { decodeJwt, importPKCS8, SignJWT } from "jose";

/**
 * Ends the app's Sign in with Apple connection when someone deletes their
 * account (Apple TN3194). The app gets a fresh authorization code from
 * Apple's sheet; the server swaps it for a token and revokes that token.
 * No Apple token is ever stored.
 *
 * Returns false, without revoking, when the code belongs to a different
 * Apple Account than the one linked to the person.
 */
export type RevokeApple = (code: string, subjects: string[]) => Promise<boolean>;

type Options = {
  /** The .p8 key with Sign in with Apple turned on. */
  key?: string;
  keyId?: string;
  teamId?: string;
  /** The app's bundle id. */
  clientId?: string;
  /** For tests. */
  fetch?: typeof fetch;
};

const APPLE = "https://appleid.apple.com";

export function appleRevoker(opts: Options): RevokeApple | undefined {
  const { key, keyId, teamId, clientId } = opts;
  if (!key || !keyId || !teamId || !clientId) return undefined;
  const send = opts.fetch ?? fetch;

  return async (code, subjects) => {
    const secret = await new SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: keyId })
      .setIssuer(teamId).setSubject(clientId).setAudience(APPLE)
      .setIssuedAt().setExpirationTime("5m")
      .sign(await importPKCS8(key, "ES256"));
    const post = async (path: string, fields: Record<string, string>) => {
      const res = await send(`${APPLE}${path}`, {
        method: "POST",
        headers: { "content-type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ client_id: clientId, client_secret: secret, ...fields }).toString(),
        signal: AbortSignal.timeout(8_000),
      });
      if (!res.ok) throw new Error(`Apple ${path}: ${res.status}`);
      return res;
    };
    const tokens = (await (await post("/auth/token", { grant_type: "authorization_code", code })).json()) as {
      refresh_token?: string;
      id_token?: string;
    };
    // Straight from Apple over TLS, so the signature needs no second check.
    const subject = tokens.id_token ? decodeJwt(tokens.id_token).sub : undefined;
    if (!tokens.refresh_token || !subject || !subjects.includes(subject)) return false;
    await post("/auth/revoke", { token: tokens.refresh_token, token_type_hint: "refresh_token" });
    return true;
  };
}
