import pg from "pg";

// Return dates (Postgres type 1082) as plain YYYY-MM-DD strings, never as
// JS Dates shifted by the server's time zone.
pg.types.setTypeParser(1082, (v) => v);
// numeric -> number (load_kg, work_split).
pg.types.setTypeParser(1700, (v) => Number(v));

export type Db = pg.Pool;
export type Tx = pg.PoolClient;

export function createPool(url: string): Db {
  return new pg.Pool({ ...connectionOptions(url), max: Number(process.env.DB_POOL_SIZE ?? 10) });
}

/**
 * Read sslmode the way libpq (and the Python worker) does, so one
 * DATABASE_URL works for both: require = encrypted, certificate not
 * checked; verify-full = encrypted and checked. node-pg would otherwise
 * treat require as verify-full and refuse Supabase's pooler certificate.
 * With that certificate's issuer in DATABASE_CA_CERT it is always checked.
 */
export function connectionOptions(url: string, ca = process.env.DATABASE_CA_CERT): pg.PoolConfig {
  if (ca) {
    const checked = new URL(url);
    checked.searchParams.delete("sslmode");
    return { connectionString: checked.toString(), ssl: { ca, rejectUnauthorized: true } };
  }
  if (!/[?&]sslmode=/.test(url)) return { connectionString: url };
  const parsed = new URL(url);
  const mode = parsed.searchParams.get("sslmode");
  parsed.searchParams.delete("sslmode");
  const connectionString = parsed.toString();
  if (mode === "require" || mode === "prefer") return { connectionString, ssl: { rejectUnauthorized: false } };
  if (mode === "verify-ca" || mode === "verify-full") return { connectionString, ssl: true };
  return { connectionString };
}

/** Run fn in one transaction; rolls back on any error. */
export async function tx<T>(db: Db, fn: (client: Tx) => Promise<T>): Promise<T> {
  const client = await db.connect();
  try {
    await client.query("begin");
    const out = await fn(client);
    await client.query("commit");
    return out;
  } catch (err) {
    await client.query("rollback").catch(() => {});
    throw err;
  } finally {
    client.release();
  }
}
