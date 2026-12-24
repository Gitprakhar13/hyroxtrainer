import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from "node:crypto";

/**
 * Health answers (injuries, limits, age, height, weight, sex) are encrypted
 * before they reach the database: AES-256-GCM with a key made for each
 * person from HEALTH_DATA_KEY, so one person's text can't be opened as
 * another's. The engine reads the same format (engine/hyrox_engine/health_box.py);
 * change both together.
 *
 * Without HEALTH_DATA_KEY (local runs) they are stored as they are.
 */
const PREFIX = "v1.";
const HEALTH_FIELDS = ["constraints", "athlete"] as const;

type PlanRequest = Record<string, unknown>;

/** HEALTH_DATA_KEY: 64 hex characters (32 bytes). */
function masterKey(): Buffer | null {
  const hex = process.env.HEALTH_DATA_KEY?.trim();
  if (!hex) return null;
  if (!/^[0-9a-f]{64}$/i.test(hex)) throw new Error("HEALTH_DATA_KEY must be 64 hex characters");
  return Buffer.from(hex, "hex");
}

const personKey = (master: Buffer, userId: string) =>
  Buffer.from(hkdfSync("sha256", master, "", `hyrox-health-v1:${userId.toLowerCase()}`, 32));

/** The plan request with its health answers encrypted into health_enc. */
export function sealRequest(request: PlanRequest, userId: string): PlanRequest {
  const master = masterKey();
  const health = Object.fromEntries(HEALTH_FIELDS.filter((k) => request[k] !== undefined).map((k) => [k, request[k]]));
  if (!master || !Object.values(health).some((v) => v && Object.keys(v as object).length)) return request;
  const nonce = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", personKey(master, userId), nonce);
  const text = Buffer.concat([cipher.update(JSON.stringify(health), "utf8"), cipher.final()]);
  const { constraints: _c, athlete: _a, ...rest } = request;
  return { ...rest, health_enc: PREFIX + Buffer.concat([nonce, text, cipher.getAuthTag()]).toString("base64") };
}

/** The other way round. Requests stored before encryption pass through. */
export function openRequest(request: PlanRequest, userId: string): PlanRequest {
  const { health_enc: sealed, ...rest } = request;
  if (typeof sealed !== "string") return request;
  const master = masterKey();
  if (!master) throw new Error("HEALTH_DATA_KEY is not set, and this plan's health answers are encrypted");
  if (!sealed.startsWith(PREFIX)) throw new Error("Unknown health_enc format");
  const raw = Buffer.from(sealed.slice(PREFIX.length), "base64");
  const decipher = createDecipheriv("aes-256-gcm", personKey(master, userId), raw.subarray(0, 12));
  decipher.setAuthTag(raw.subarray(-16));
  const text = Buffer.concat([decipher.update(raw.subarray(12, -16)), decipher.final()]);
  return { ...rest, ...JSON.parse(text.toString("utf8")) };
}
