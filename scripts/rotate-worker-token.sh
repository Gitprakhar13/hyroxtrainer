#!/usr/bin/env bash
# Rotates the worker token (the shared secret the API and the scheduler sweep
# send to the engine's POST /drain). Run it if the token was ever printed,
# pasted or shared. It never prints the token.
#
#   REGION=us-east5 scripts/rotate-worker-token.sh
#
# Steps: add a new secret version, point both services at it (new revisions),
# update the sweep's Authorization header, then disable the old versions.
set -euo pipefail

REGION="${REGION:-us-east5}"
case "$REGION" in
  us-east5) DEFAULT_SCHEDULER_REGION=us-east4 ;;
  *) DEFAULT_SCHEDULER_REGION="$REGION" ;;
esac
SCHEDULER_REGION="${SCHEDULER_REGION:-$DEFAULT_SCHEDULER_REGION}"
SECRET=hyrox-worker-token

OLD_VERSIONS="$(gcloud secrets versions list "$SECRET" --filter='state=ENABLED' --format='value(name)')"

echo "==> Adding a new worker token version"
openssl rand -hex 32 | tr -d '\n' | gcloud secrets versions add "$SECRET" --data-file=- --quiet >/dev/null

echo "==> Rolling both services onto it"
for svc in hyrox-engine hyrox-api; do
  gcloud run services update "$svc" --region "$REGION" --quiet \
    --update-secrets "WORKER_TOKEN=$SECRET:latest" >/dev/null
done

echo "==> Updating the retry sweep"
TOKEN="$(gcloud secrets versions access latest --secret "$SECRET")"
if ! err="$(gcloud scheduler jobs update http hyrox-engine-sweep --location "$SCHEDULER_REGION" \
  --update-headers "Authorization=Bearer $TOKEN" --quiet 2>&1 >/dev/null)"; then
  printf '%s\n' "${err//$TOKEN/[token hidden]}" >&2   # never print the token
  exit 1
fi
unset TOKEN

echo "==> Disabling the old versions"
for v in $OLD_VERSIONS; do
  v="${v##*/}"
  gcloud secrets versions disable "$v" --secret "$SECRET" --quiet >/dev/null
  echo "  disabled version $v"
done

WORKER_URL="$(gcloud run services describe hyrox-engine --region "$REGION" --format='value(status.url)')"
echo "==> Checking: the old token must now be refused"
code="$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Authorization: Bearer old' "$WORKER_URL/drain")"
[[ "$code" == 401 ]] && echo "  unauthenticated drain -> 401, good" || echo "  unexpected status $code"
echo "Done. Run the sweep once to confirm the new token: gcloud scheduler jobs run hyrox-engine-sweep --location $SCHEDULER_REGION"
