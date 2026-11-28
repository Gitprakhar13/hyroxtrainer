#!/usr/bin/env bash
# Archive HyroxTrainer and upload it to App Store Connect for TestFlight.
# Run on the Mac, from the repo root, after signing in to Xcode
# (Settings > Accounts) with the Apple ID on team U5GLJARWCZ.
#
#   scripts/testflight.sh            archive and upload
#   UPLOAD=0 scripts/testflight.sh   archive and export an .ipa only
#
# The build number is a timestamp, so every upload is unique.
set -euo pipefail

cd "$(dirname "$0")/../ios"
SECRETS=Config/Secrets.xcconfig
[ -f "$SECRETS" ] || { echo "Missing ios/$SECRETS (copy Secrets.example.xcconfig)"; exit 1; }

# A TestFlight build runs on a phone, so it must point at the hosted backend.
for key in SUPABASE_URL CORE_API_URL; do
  line=$(grep -E "^\s*$key\s*=" "$SECRETS" || true)
  case "$line" in
    *https:*) ;;
    *) echo "$key in ios/$SECRETS must be an https URL for TestFlight (not localhost)."; exit 1 ;;
  esac
  case "$line" in
    *127.0.0.1*|*localhost*) echo "$key points at this Mac; use the hosted URL."; exit 1 ;;
  esac
done

BUILD_NUMBER=${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}
OUT=build/testflight
ARCHIVE="$OUT/HyroxTrainer-$BUILD_NUMBER.xcarchive"
mkdir -p "$OUT"

xcodegen generate --quiet

echo "Archiving build $BUILD_NUMBER..."
xcodebuild archive \
  -project HyroxTrainer.xcodeproj \
  -scheme HyroxTrainer \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  | tail -n 20

OPTIONS=Config/ExportOptions.plist
if [ "${UPLOAD:-1}" = "0" ]; then
  OPTIONS="$OUT/ExportOptions-local.plist"
  sed 's#<string>upload</string>#<string>export</string>#' Config/ExportOptions.plist > "$OPTIONS"
fi

echo "Exporting${UPLOAD:+ and uploading}..."
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$OPTIONS" \
  -exportPath "$OUT/export-$BUILD_NUMBER" \
  -allowProvisioningUpdates \
  | tail -n 20

echo "Done: build $BUILD_NUMBER. It shows in App Store Connect > TestFlight after processing (about 10 to 30 minutes)."
