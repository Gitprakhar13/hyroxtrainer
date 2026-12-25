# Deploying the backend (Cloud Run)

Supabase hosts Postgres and Auth. The Core API (`api/`) and the Training
Engine worker (`engine/`) run on Google Cloud Run and scale to zero when
nobody is using them.

```
iPhone / simulator ──► hyrox-api (Cloud Run) ──► Supabase Postgres
                              │ Cloud Tasks queue      ▲
                              ▼ POST /drain?wait=1     │
                        hyrox-engine (Cloud Run) ──────┘
                              ▲
        Cloud Scheduler, every 5 min (retries) ┘
```

When the app asks for a plan, the API queues a `plan.generate` job and
wakes the worker, which builds the plan and stores it as a draft. The
scheduler sweep picks up anything that was retried or missed.

The engine is billed only while a request is open, and it has no CPU
between requests. So nothing may answer first and work afterwards: the
API's wakes go through a Cloud Tasks queue, which holds `/drain?wait=1`
open until the work is done, and the sweep waits the same way. Don't
deploy it with `--no-cpu-throttling`: together with the sweep that keeps
one instance billed around the clock (about $44 a month).

## One-time setup

1. Install the Google Cloud CLI and sign in:
   ```sh
   brew install --cask google-cloud-sdk
   gcloud auth login
   gcloud config set project <project-id>      # the project that has your Google sign-in client
   ```
2. Turn on billing for that project (console.cloud.google.com > Billing).
   Idle cost is close to zero; Cloud Scheduler's first three jobs are free.
3. In Supabase, open **Connect > Session pooler** and copy the connection
   string. You'll paste it once, with your database password filled in. Use
   the session pooler (IPv4), not the direct connection (IPv6 only, which
   Cloud Run can't reach).
4. Note your Supabase project's region (Project Settings > General) and
   pick the closest Google region: `us-east-2` (Ohio) → `us-east5` (the default), `us-east-1` → `us-east4`, `us-west-1` → `us-west2`.

## Deploy (and redeploy)

From the repo root, on `main`:

```sh
REGION=us-east5 SUPABASE_URL=https://<ref>.supabase.co scripts/deploy-cloudrun.sh
```

The first run enables the APIs, stores the connection string and a random
worker token in Secret Manager, deploys both services and creates the
sweep. Later runs just redeploy. It ends by checking `/health` on both (Cloud Run reserves `/healthz`)
and printing the API URL.

Then point the app at it in `ios/Config/Secrets.xcconfig`:

```
CORE_API_URL = https:/$()/hyrox-api-xxxxx.a.run.app
```

## Coach push notifications (one time)

The engine sends the coach's notifications through Apple Push (APNs) with a
token key. Until the key is stored, notifications are simply off.

1. developer.apple.com > Account > Certificates, Identifiers & Profiles > Keys > the + button.
2. Name it "HyroxTrainer push", tick **Apple Push Notifications service (APNs)**, then Continue and Register.
3. Download the key (a file named `AuthKey_<KEY ID>.p8`; Apple lets you download it only once).
4. On the Mac, from the repo root: `scripts/setup-apns.sh ~/Downloads/AuthKey_<KEY ID>.p8`
5. Redeploy: `REGION=us-east5 SUPABASE_URL=... scripts/deploy-cloudrun.sh`. The last check prints `{"ok": true}` for push.

The key covers both the sandbox (Xcode debug builds) and production
(TestFlight and the App Store).

## Disconnecting Sign in with Apple on Delete Account (one time)

Apple asks apps to end the Sign in with Apple connection when an account is
deleted. Until this key is stored, accounts are still fully deleted, but the
app stays listed under the person's Apple Account.

1. developer.apple.com > Account > Certificates, Identifiers & Profiles > Keys > the + button.
2. Name it "HyroxTrainer sign in", tick **Sign in with Apple**, click **Configure**, choose the app's bundle id, then Save, Continue and Register.
3. Download the key (`AuthKey_<KEY ID>.p8`; Apple lets you download it only once).
4. On the Mac, from the repo root: `scripts/setup-apple-signin.sh ~/Downloads/AuthKey_<KEY ID>.p8`
5. Redeploy with `scripts/deploy-cloudrun.sh`.

## Privacy: policies, health answers and the database certificate

- The API serves the policies at `/privacy` and `/health-privacy`. Put the
  first one in App Store Connect as the privacy policy URL. To change the
  contact address on them, edit `CONTACT_EMAIL` near the top of
  `scripts/deploy-cloudrun.sh` and redeploy. No app update is needed.
- Injuries, limits, age, height, weight and sex are encrypted with the
  secret `hyrox-health-key`, which the first deploy creates. **Never delete
  it or replace it**: the stored answers can't be read without it. Once a
  deploy has encrypted answers, don't go back to a version from before it.
- `scripts/setup-database-ca.sh <certificate>` (one time) makes both
  services check the database's certificate.

## Notes

- Tokens: the API checks Supabase access tokens against the project's
  published keys (`/auth/v1/.well-known/jwks.json`). Projects still on the
  legacy HS256 secret also need `SUPABASE_JWT_SECRET` set on `hyrox-api`.
- The worker URL is public but every call needs the worker token.
- Logs: Cloud Run > hyrox-api or hyrox-engine > Logs.
- Rotate the worker token (if it was ever shown or shared): `scripts/rotate-worker-token.sh`.
- Rotate the database password: update it in Supabase, then
  `gcloud secrets versions add hyrox-database-url --data-file=-` and redeploy.
