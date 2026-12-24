/**
 * Wakes the Training Engine worker after a job is queued in ops.jobs. The
 * worker scales to zero, so without this a job would wait for the
 * scheduler's next sweep. Failures are logged, never surfaced: the job is
 * safely in ops.jobs either way, and the sweep picks it up.
 *
 * On Cloud Run the wake goes through a Cloud Tasks queue, which calls the
 * worker's POST /drain?wait=1 and holds that request open until the work is
 * done. The worker is billed, and has CPU, only while a request is open, so
 * a plan that takes a minute needs someone to wait for it and the app's
 * request can't. Without a queue (local runs) the worker is called directly.
 */
export type WakeWorker = () => Promise<void>;

type Options = {
  url?: string;
  token?: string;
  /** projects/<project>/locations/<region>/queues/<name> */
  queue?: string;
  timeoutMs?: number;
  /** For tests. */
  fetch?: typeof fetch;
};

const METADATA_TOKEN =
  "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token";

export function workerWaker(opts: Options): WakeWorker {
  const { url, token, queue } = opts;
  if (!url || !token) return async () => {};
  const send = opts.fetch ?? fetch;
  const timeoutMs = opts.timeoutMs ?? 15_000;
  const drain = `${url.replace(/\/$/, "")}/drain`;
  const auth = { authorization: `Bearer ${token}` };
  const googleToken = queue ? googleTokenSource(send) : undefined;

  return async () => {
    try {
      const signal = AbortSignal.timeout(timeoutMs);
      const res = googleToken
        ? await send(`https://cloudtasks.googleapis.com/v2/${queue}/tasks`, {
            method: "POST",
            headers: { authorization: `Bearer ${await googleToken(signal)}`, "content-type": "application/json" },
            body: JSON.stringify({
              task: {
                // As long as the worker's own request timeout.
                dispatchDeadline: "300s",
                httpRequest: { url: `${drain}?wait=1`, httpMethod: "POST", headers: auth },
              },
            }),
            signal,
          })
        : await send(drain, { method: "POST", headers: auth, signal });
      if (!res.ok) console.warn(`worker wake: ${res.status}`);
    } catch (err) {
      console.warn(`worker wake failed: ${(err as Error).name}`);
    }
  };
}

/** The API's own Google identity, from Cloud Run's metadata server. */
function googleTokenSource(send: typeof fetch) {
  let value = "";
  let expiresAt = 0;
  return async (signal: AbortSignal): Promise<string> => {
    if (Date.now() < expiresAt - 60_000) return value;
    const res = await send(METADATA_TOKEN, { headers: { "metadata-flavor": "Google" }, signal });
    if (!res.ok) throw new Error(`metadata token: ${res.status}`);
    const body = (await res.json()) as { access_token: string; expires_in: number };
    value = body.access_token;
    expiresAt = Date.now() + body.expires_in * 1000;
    return value;
  };
}
