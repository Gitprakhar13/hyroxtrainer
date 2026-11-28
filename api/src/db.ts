import pg from "pg";

// Return dates (Postgres type 1082) as plain YYYY-MM-DD strings, never as
// JS Dates shifted by the server's time zone.
pg.types.setTypeParser(1082, (v) => v);
// numeric -> number (load_kg, work_split).
pg.types.setTypeParser(1700, (v) => Number(v));

export type Db = pg.Pool;
export type Tx = pg.PoolClient;

export function createPool(url: string): Db {
  return new pg.Pool({ connectionString: url, max: Number(process.env.DB_POOL_SIZE ?? 10) });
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
