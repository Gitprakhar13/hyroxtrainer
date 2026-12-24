import { afterEach, describe, expect, it, vi } from "vitest";
import { workerWaker } from "../src/worker.js";

const QUEUE = "projects/p/locations/us-east4/queues/hyrox-engine-wake";
type Call = { url: string; init: RequestInit };

function fakeFetch(taskStatus = 200) {
  const calls: Call[] = [];
  const send = (async (url: string, init: RequestInit) => {
    calls.push({ url, init });
    if (url.startsWith("http://metadata.google.internal/")) {
      return Response.json({ access_token: "google-token", expires_in: 3600 });
    }
    return new Response("{}", { status: taskStatus });
  }) as unknown as typeof fetch;
  return { calls, send };
}

describe("workerWaker", () => {
  afterEach(() => vi.restoreAllMocks());

  it("queues a task that holds the drain open until the work is done", async () => {
    const { calls, send } = fakeFetch();
    const wake = workerWaker({ url: "https://engine.example/", token: "worker-token", queue: QUEUE, fetch: send });
    await wake();
    await wake();
    const tasks = calls.filter((c) => c.url.startsWith("https://cloudtasks.googleapis.com/"));
    expect(calls.length - tasks.length).toBe(1); // the Google token is reused
    expect(tasks).toHaveLength(2);
    expect(tasks[0]!.url).toBe(`https://cloudtasks.googleapis.com/v2/${QUEUE}/tasks`);
    expect(tasks[0]!.init.headers).toMatchObject({ authorization: "Bearer google-token" });
    expect(JSON.parse(tasks[0]!.init.body as string)).toEqual({
      task: {
        dispatchDeadline: "300s",
        httpRequest: {
          url: "https://engine.example/drain?wait=1",
          httpMethod: "POST",
          headers: { authorization: "Bearer worker-token" },
        },
      },
    });
  });

  it("logs a refused task and never throws or prints a token", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const { send } = fakeFetch(403);
    await workerWaker({ url: "https://engine.example", token: "worker-token", queue: QUEUE, fetch: send })();
    expect(warn.mock.calls).toEqual([["worker wake: 403"]]);
  });

  it("calls the worker directly when there is no queue", async () => {
    const { calls, send } = fakeFetch();
    await workerWaker({ url: "https://engine.example", token: "worker-token", fetch: send })();
    expect(calls.map((c) => c.url)).toEqual(["https://engine.example/drain"]);
  });
});
