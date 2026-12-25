#!/usr/bin/env bash
# Makes the API and the engine check that they talk to the real Supabase
# database, not only encrypt the connection. One time:
#
#   1. Supabase dashboard > Project Settings > Database > SSL Configuration
#      > Download certificate
#   2. scripts/setup-database-ca.sh ~/Downloads/prod-ca-2021.crt
#   3. scripts/deploy-cloudrun.sh
#
# A new version that can't connect with it never gets traffic: the deploy
# fails and the running version stays.
set -euo pipefail
CERT="${1:?Usage: scripts/setup-database-ca.sh <certificate.crt>}"
grep -q "BEGIN CERTIFICATE" "$CERT" || { echo "That file doesn't look like a certificate."; exit 1; }
if gcloud secrets describe hyrox-database-ca >/dev/null 2>&1; then
  gcloud secrets versions add hyrox-database-ca --data-file="$CERT" --quiet >/dev/null
else
  gcloud secrets create hyrox-database-ca --data-file="$CERT" --replication-policy=automatic --quiet >/dev/null
fi
echo "Stored the database certificate. Now run scripts/deploy-cloudrun.sh."
