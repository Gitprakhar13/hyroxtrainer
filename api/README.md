# Core API

The REST API the iOS app calls (architecture doc, "API surface"). TypeScript
on Node 22 with Hono and `pg`. The contract is [openapi.yaml](openapi.yaml);
a test fails if a route is added without documenting it.

## What it does today

| Endpoint | What it does |
| --- | --- |
| `GET /v1/me` | The signed-in person and their active plan id |
| `POST /v1/plans` | Create a goal and queue plan generation; returns `202` with a job |
| `GET /v1/jobs/{id}` | Poll the job; on success `result.plan_id` is a draft plan |
| `GET /v1/plans`, `GET /v1/plans/{id}` | List plans; one plan with goal, targets, prediction, phases, weeks, sessions, blocks |
| `POST /v1/plans/{id}/accept` | Accept the draft; it becomes the active plan, others pause |
| `POST /v1/plans/{id}/activate`, `/archive` | Switch plans; archive |
| `PATCH /v1/sessions/{id}` | Move a session within its week onto a free day, or skip it; writes a plan version |
| `GET /v1/today?date=` | Today's sessions, week, next session and logs |
| `POST /v1/logs`, `GET /v1/logs`, `PATCH /v1/logs/{id}` | Log a session with an `Idempotency-Key`; list; correct |

Plan generation runs in the Training Engine worker (`python -m hyrox_engine worker`),
which claims `plan.generate` jobs from `ops.jobs` and saves the plan as a draft.

## Rules it enforces

- Every `/v1` call needs a Supabase access token (`role: authenticated`). Other
  people's plans, sessions, logs and jobs answer `404`, never `403`.
- Injuries and limits in `POST /v1/plans` need the `health_data` consent.
- Logs need an `Idempotency-Key`; a retry returns the first log with `200`.
- Moves stay inside the week, before race day, and off days that already have a session.

## Run it

```sh
npm ci
DATABASE_URL=postgres://... SUPABASE_URL=https://<ref>.supabase.co npm run dev
```

| Variable | Meaning |
| --- | --- |
| `DATABASE_URL` | Postgres connection with the service role (bypasses RLS; the API checks ownership itself) |
| `SUPABASE_URL` | Verifies tokens against the project's JWKS (`/auth/v1/.well-known/jwks.json`) |
| `SUPABASE_JWT_SECRET` | Optional: legacy HS256 secret, for HS256 tokens (used by tests) |
| `WORKER_URL`, `WORKER_TOKEN` | Optional: wake the engine worker (`POST /drain`) after queueing a job |
| `WORKER_QUEUE` | Optional: wake it through this Cloud Tasks queue (`projects/…/locations/…/queues/…`), as on Cloud Run |
| `PORT` | Default 8080 |

Deploying: [docs/deploy.md](../docs/deploy.md).

## Test it

Needs Postgres binaries, and Python with `pip install "./engine[worker]"` for the worker:

```sh
scripts/with-test-db.sh npm --prefix api test   # from the repo root
```
