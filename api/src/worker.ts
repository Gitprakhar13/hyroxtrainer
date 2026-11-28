/**
 * Wakes the Training Engine worker after a job is queued (POST /drain on
 * the worker service). The worker scales to zero, so without this a job
 * would wait for the scheduler's next sweep. Failures are logged, never
 * surfaced: the job is safely in ops.jobs either way.
 */
export type WakeWorker = () => Promise<void>;

export function workerWaker(opts: { url?: string; token?: string; timeoutMs?: number }): WakeWorker {
  const { url, token } = opts;
  if (!url || !token) return async () => {};
  const endpoint = `${url.replace(/\/$/, "")}/drain`;
  return async () => {
    try {
      const res = await fetch(endpoint, {
        method: "POST",
        headers: { authorization: `Bearer ${token}` },
        signal: AbortSignal.timeout(opts.timeoutMs ?? 15_000),
      });
      if (!res.ok) console.warn(`worker wake: ${res.status}`);
    } catch (err) {
      console.warn(`worker wake failed: ${(err as Error).name}`);
    }
  };
}
