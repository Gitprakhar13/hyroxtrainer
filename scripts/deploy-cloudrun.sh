#!/usr/bin/env bash
# Deploys the Core API and the Training Engine worker to Google Cloud Run.
# Safe to re-run: it creates what's missing and redeploys both services.
#
#   gcloud auth login
#   gcloud config set project <your-project-id>
#   SUPABASE_URL=https://<ref>.supabase.co scripts/deploy-cloudrun.sh
#
# The first run asks for the database connection string (Supabase dashboard
# > Connect > Session pooler, with your database password filled in) and
# stores it in Secret Manager. It is never written to disk or printed.
#
# What it sets up (all scale to zero when idle):
#   hyrox-engine      worker; drains ops.jobs on POST /drain (token protected).
#                     Billed only while a request is open, so every caller
#                     waits for the work (/drain?wait=1)
#   hyrox-api         Core API the app calls; wakes the worker after queueing
#   hyrox-engine-wake  Cloud Tasks queue that carries those wakes
#   hyrox-engine-sweep  Cloud Scheduler call to /drain every 5 min, for retries
#
# The engine writes plans with Gemini through Vertex AI, signed in as the
# runtime service account (no API key). GEMINI_MODEL overrides the model;
# GEMINI_LITE_MODEL can set a cheaper one for session details and weekly reviews.
set -euo pipefail
cd "$(dirname "$0")/.."

# The public address on the privacy policy pages. To change it, edit this
# line and run this script again; the app and the policy text stay as they are.
CONTACT_EMAIL="${CONTACT_EMAIL:-prakhar1390@gmail.com}"

# Pick the Google region closest to your Supabase project's region
# (Supabase us-east-2 Ohio -> us-east5 Columbus, us-east-1 -> us-east4,
# us-west-1 -> us-west2). SCHEDULER_REGION overrides where the sweep lives.
REGION="${REGION:-us-east5}"
# Cloud Scheduler isn't offered in every Cloud Run region (not us-east5).
case "$REGION" in
  us-east5) DEFAULT_SCHEDULER_REGION=us-east4 ;;
  *) DEFAULT_SCHEDULER_REGION="$REGION" ;;
esac
SCHEDULER_REGION="${SCHEDULER_REGION:-$DEFAULT_SCHEDULER_REGION}"
# The wake queue lives next to the sweep.
TASKS_REGION="${TASKS_REGION:-$SCHEDULER_REGION}"
QUEUE=hyrox-engine-wake
PROJECT="$(gcloud config get-value project 2>/dev/null)"
: "${SUPABASE_URL:?Set SUPABASE_URL, for example https://<ref>.supabase.co}"
[[ -n "$PROJECT" ]] || { echo "Run: gcloud config set project <your-project-id>"; exit 1; }

echo "Project $PROJECT, region $REGION"

echo "==> Enabling APIs (first run takes a minute)"
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com \
  secretmanager.googleapis.com cloudscheduler.googleapis.com cloudtasks.googleapis.com aiplatform.googleapis.com --quiet

secret_exists() { gcloud secrets describe "$1" >/dev/null 2>&1; }

if ! secret_exists hyrox-database-url; then
  echo "==> Database connection string"
  echo "Supabase dashboard > Connect > Session pooler. Paste it with your password in it."
  echo "(Input is hidden.)"
  read -r -s -p "DATABASE_URL: " DB_URL; echo
  [[ "$DB_URL" == postgres* ]] || { echo "That doesn't look like a postgres:// URL."; exit 1; }
  [[ "$DB_URL" == *sslmode=* ]] || DB_URL="${DB_URL}$([[ "$DB_URL" == *\?* ]] && echo '&' || echo '?')sslmode=require"
  printf '%s' "$DB_URL" | gcloud secrets create hyrox-database-url --data-file=- --replication-policy=automatic --quiet
  unset DB_URL
fi

if ! secret_exists hyrox-worker-token; then
  echo "==> Creating the worker token"
  openssl rand -hex 32 | tr -d '\n' | gcloud secrets create hyrox-worker-token --data-file=- --replication-policy=automatic --quiet
fi

if ! secret_exists hyrox-health-key; then
  echo "==> Creating the key for health answers"
  # Never delete it or add a new version: without this exact key the stored
  # answers can't be read any more.
  openssl rand -hex 32 | tr -d '\n' | gcloud secrets create hyrox-health-key --data-file=- --replication-policy=automatic --quiet
fi

# Cloud Run runs as the default compute service account; let it read these secrets.
NUMBER="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
RUNTIME_SA="${NUMBER}-compute@developer.gserviceaccount.com"
# Source deploys build with the same account on newer projects.
gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$RUNTIME_SA" \
  --role=roles/run.builder --condition=None --quiet >/dev/null
# The engine calls Gemini on Vertex AI as this account.
gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$RUNTIME_SA" \
  --role=roles/aiplatform.user --condition=None --quiet >/dev/null
for s in hyrox-database-url hyrox-worker-token hyrox-health-key; do
  gcloud secrets add-iam-policy-binding "$s" --member="serviceAccount:$RUNTIME_SA" \
    --role=roles/secretmanager.secretAccessor --quiet >/dev/null
done

# Coach push notifications: on once scripts/setup-apns.sh has stored the key.
APNS_TEAM_ID="${APNS_TEAM_ID:-U5GLJARWCZ}"
APNS_TOPIC="${APNS_TOPIC:-com.prakharsrivastava.hyroxtrainer}"
SHARED_SECRETS="DATABASE_URL=hyrox-database-url:latest,WORKER_TOKEN=hyrox-worker-token:latest,HEALTH_DATA_KEY=hyrox-health-key:1"
if secret_exists hyrox-database-ca; then
  gcloud secrets add-iam-policy-binding hyrox-database-ca --member="serviceAccount:$RUNTIME_SA" \
    --role=roles/secretmanager.secretAccessor --quiet >/dev/null
  SHARED_SECRETS="$SHARED_SECRETS,DATABASE_CA_CERT=hyrox-database-ca:latest"
else
  echo "The database's certificate isn't checked yet: see scripts/setup-database-ca.sh"
fi
ENGINE_SECRETS="$SHARED_SECRETS"
ENGINE_PUSH_ENV=""
if secret_exists hyrox-apns-key; then
  gcloud secrets add-iam-policy-binding hyrox-apns-key --member="serviceAccount:$RUNTIME_SA" \
    --role=roles/secretmanager.secretAccessor --quiet >/dev/null
  APNS_KEY_ID="$(gcloud secrets describe hyrox-apns-key --format='value(labels.key-id)' | tr 'a-z' 'A-Z')"
  ENGINE_SECRETS="$ENGINE_SECRETS,APNS_KEY=hyrox-apns-key:latest"
  ENGINE_PUSH_ENV=",APNS_KEY_ID=$APNS_KEY_ID,APNS_TEAM_ID=$APNS_TEAM_ID,APNS_TOPIC=$APNS_TOPIC"
  echo "Push notifications on (key $APNS_KEY_ID)"
else
  echo "Push notifications off: run scripts/setup-apns.sh with your AuthKey_<id>.p8 to turn them on"
fi

# Delete Account disconnects Sign in with Apple once
# scripts/setup-apple-signin.sh has stored that key.
API_SECRETS="$SHARED_SECRETS"
API_APPLE_ENV=""
if secret_exists hyrox-apple-signin-key; then
  gcloud secrets add-iam-policy-binding hyrox-apple-signin-key --member="serviceAccount:$RUNTIME_SA" \
    --role=roles/secretmanager.secretAccessor --quiet >/dev/null
  APPLE_KEY_ID="$(gcloud secrets describe hyrox-apple-signin-key --format='value(labels.key-id)' | tr 'a-z' 'A-Z')"
  API_SECRETS="$API_SECRETS,APPLE_SIGNIN_KEY=hyrox-apple-signin-key:latest"
  API_APPLE_ENV=",APPLE_SIGNIN_KEY_ID=$APPLE_KEY_ID,APPLE_TEAM_ID=$APNS_TEAM_ID,APPLE_CLIENT_ID=$APNS_TOPIC"
  echo "Sign in with Apple is disconnected on Delete Account (key $APPLE_KEY_ID)"
else
  echo "Delete Account won't disconnect Sign in with Apple yet: see scripts/setup-apple-signin.sh"
fi

# Keep AI processing in the United States when Google offers the model
# there, else use the global endpoint. GEMINI_LOCATION overrides.
MODEL="${GEMINI_MODEL:-gemini-3.5-flash}"
if [[ -z "${GEMINI_LOCATION:-}" ]]; then
  US_STATUS="$(curl -sS -o /dev/null -w '%{http_code}' -X POST \
    -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "Content-Type: application/json" \
    -d '{"contents":[{"role":"user","parts":[{"text":"Say ok"}]}],"generationConfig":{"maxOutputTokens":16}}' \
    "https://aiplatform.us.rep.googleapis.com/v1/projects/$PROJECT/locations/us/publishers/google/models/$MODEL:generateContent" || true)"
  if [[ "$US_STATUS" == 200 ]]; then GEMINI_LOCATION=us; else GEMINI_LOCATION=global; fi
  echo "Gemini location: $GEMINI_LOCATION (United States endpoint answered $US_STATUS)"
fi

echo "==> Setting up the wake queue"
# The scheduler sweep is the safety net, so a wake is only tried a few times.
QUEUE_FLAGS=(--location "$TASKS_REGION" --max-attempts 3 --min-backoff 10s --quiet)
if gcloud tasks queues describe "$QUEUE" --location "$TASKS_REGION" >/dev/null 2>&1; then
  gcloud tasks queues update "$QUEUE" "${QUEUE_FLAGS[@]}" >/dev/null
else
  gcloud tasks queues create "$QUEUE" "${QUEUE_FLAGS[@]}" >/dev/null
fi
# The API adds wakes to the queue as the runtime account.
gcloud tasks queues add-iam-policy-binding "$QUEUE" --location "$TASKS_REGION" \
  --member="serviceAccount:$RUNTIME_SA" --role=roles/cloudtasks.enqueuer --quiet >/dev/null

echo "==> Deploying the engine worker"
# Billing mode is set at the end, once every caller waits for the work.
gcloud run deploy hyrox-engine --source engine --region "$REGION" --quiet \
  --allow-unauthenticated \
  --set-secrets "$ENGINE_SECRETS" \
  --set-env-vars "GEMINI_MODEL=$MODEL,GEMINI_LITE_MODEL=${GEMINI_LITE_MODEL:-},GEMINI_LOCATION=$GEMINI_LOCATION,GEMINI_PROJECT=$PROJECT,GEMINI_BUDGET_S=${GEMINI_BUDGET_S:-110}$ENGINE_PUSH_ENV" \
  --cpu 1 --memory 512Mi --min-instances 0 --max-instances 3 --concurrency 4 --timeout 300
WORKER_URL="$(gcloud run services describe hyrox-engine --region "$REGION" --format='value(status.url)')"

echo "==> Deploying the Core API"
gcloud run deploy hyrox-api --source api --region "$REGION" --quiet \
  --allow-unauthenticated \
  --set-env-vars "SUPABASE_URL=$SUPABASE_URL,WORKER_URL=$WORKER_URL,WORKER_QUEUE=projects/$PROJECT/locations/$TASKS_REGION/queues/$QUEUE,CONTACT_EMAIL=$CONTACT_EMAIL$API_APPLE_ENV" \
  --set-secrets "$API_SECRETS" \
  --cpu 1 --memory 512Mi --min-instances 0 --max-instances 5 --timeout 60
API_URL="$(gcloud run services describe hyrox-api --region "$REGION" --format='value(status.url)')"

echo "==> Scheduling the retry sweep"
TOKEN="$(gcloud secrets versions access latest --secret hyrox-worker-token)"
# Runs a gcloud command quietly; on failure prints its error with the token
# blanked out, so the token never reaches the terminal.
redacted() {
  local err
  if ! err="$("$@" 2>&1 >/dev/null)"; then
    printf '%s\n' "${err//$TOKEN/[token hidden]}" >&2
    return 1
  fi
}
SWEEP=(--location "$SCHEDULER_REGION" --schedule "*/5 * * * *" --uri "$WORKER_URL/drain?wait=1" --http-method POST
       --attempt-deadline 300s --quiet)
# create takes --headers; update takes --update-headers.
if gcloud scheduler jobs describe hyrox-engine-sweep --location "$SCHEDULER_REGION" >/dev/null 2>&1; then
  redacted gcloud scheduler jobs update http hyrox-engine-sweep "${SWEEP[@]}" --update-headers "Authorization=Bearer $TOKEN"
else
  redacted gcloud scheduler jobs create http hyrox-engine-sweep "${SWEEP[@]}" --headers "Authorization=Bearer $TOKEN"
fi
unset TOKEN

echo "==> Billing the engine only while it works"
# Always-on CPU plus a sweep every 5 minutes kept one instance billed around
# the clock. Last, because the previous API version woke the engine without
# waiting, which needs CPU after the answer.
gcloud run services update hyrox-engine --region "$REGION" --cpu-throttling --quiet

echo "==> Checking"
curl -fsS "$API_URL/health" && echo
curl -fsS "$WORKER_URL/health" && echo

echo "==> Checking Gemini (a tiny real call from the engine)"
GEMINI_CHECK="$(curl -sS -X POST -H "Authorization: Bearer $(gcloud secrets versions access latest --secret hyrox-worker-token)" \
  "$WORKER_URL/check/gemini" || true)"
echo "$GEMINI_CHECK"
if [[ "$GEMINI_CHECK" != *'"ok": true'* ]]; then
  echo "WARNING: the engine can't reach Gemini, so plans will come from the rule builder."
  echo "  Check that Vertex AI is on:  gcloud services enable aiplatform.googleapis.com"
  echo "  and the engine's account has roles/aiplatform.user ($RUNTIME_SA)."
fi
unset GEMINI_CHECK

echo "==> Checking push notifications"
curl -sS -X POST -H "Authorization: Bearer $(gcloud secrets versions access latest --secret hyrox-worker-token)" \
  "$WORKER_URL/check/push" || true
echo

cat <<EOF

Done.
  Core API: $API_URL
  Worker:   $WORKER_URL

Cloud Run serves each service at two URLs (the one above and
<service>-<project number>.<region>.run.app); both reach the same service.
If ios/Config/Secrets.xcconfig already has a CORE_API_URL for hyrox-api,
leave it. Only for a new setup, set:
  CORE_API_URL = ${API_URL/https:\/\//https:/\$()/}
EOF
