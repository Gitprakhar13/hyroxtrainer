#!/usr/bin/env bash
# Stores the Apple push key (.p8) in Secret Manager for the engine, which
# sends the coach's notifications. Run once from the repo root on the Mac,
# then run scripts/deploy-cloudrun.sh so the engine picks it up.
#
#   scripts/setup-apns.sh ~/Downloads/AuthKey_ABC123DEFG.p8
#
# The key never leaves Secret Manager and is never printed. The Key ID comes
# from the file name (AuthKey_<KEY ID>.p8) and is stored as a label.
set -euo pipefail
KEY_FILE="${1:?Pass the path to AuthKey_<KEY ID>.p8 from developer.apple.com}"
[[ -f "$KEY_FILE" ]] || { echo "No file at $KEY_FILE"; exit 1; }
NAME="$(basename "$KEY_FILE")"
[[ "$NAME" =~ ^AuthKey_([A-Z0-9]{10})\.p8$ ]] || { echo "Expected a file named AuthKey_<10-character KEY ID>.p8"; exit 1; }
KEY_ID="${BASH_REMATCH[1]}"
grep -q "BEGIN PRIVATE KEY" "$KEY_FILE" || { echo "That file doesn't look like an Apple .p8 key."; exit 1; }
KEY_ID_LOWER="$(printf '%s' "$KEY_ID" | tr 'A-Z' 'a-z')"  # labels are lowercase

if gcloud secrets describe hyrox-apns-key >/dev/null 2>&1; then
  gcloud secrets versions add hyrox-apns-key --data-file="$KEY_FILE" --quiet >/dev/null
  gcloud secrets update hyrox-apns-key --update-labels "key-id=$KEY_ID_LOWER" --quiet >/dev/null
else
  gcloud secrets create hyrox-apns-key --data-file="$KEY_FILE" --replication-policy=automatic \
    --labels "key-id=$KEY_ID_LOWER" --quiet >/dev/null
fi
echo "Stored the push key (Key ID $KEY_ID). Now run scripts/deploy-cloudrun.sh."
