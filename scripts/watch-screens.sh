#!/usr/bin/env bash
# Opens each Watch screen on the smallest and largest simulators there are
# and saves a picture. Fails if the app isn't running on any of them.
#
#   scripts/watch-screens.sh path/to/WatchApp.app out-folder
set -euo pipefail
app=$1 out=$2
mkdir -p "$out"
id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
# "udid name", one line each, in the newest watchOS there is.
watches=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = {k: v for k, v in json.load(sys.stdin)["devices"].items() if "watchOS" in k and v}
newest = max(found, key=lambda k: [int(n) for n in re.findall(r"\d+", k)])
size = lambda d: int((re.search(r"(\d+)mm", d["name"]) or [0, 0])[1])
sized = sorted((d for d in found[newest] if size(d)), key=size)
for d in {x["udid"]: x for x in (sized[0], sized[-1])}.values():
    print(d["udid"], re.sub(r"\W+", "-", d["name"]).strip("-"))
')
while read -r udid name; do
  echo "$name"
  xcrun simctl boot "$udid" </dev/null || true
  xcrun simctl bootstatus "$udid" -b </dev/null
  xcrun simctl install "$udid" "$app" </dev/null
  # The first launch on a cold simulator is slow, so it isn't pictured.
  xcrun simctl launch "$udid" "$id" -demo today </dev/null; sleep 20
  for screen in new today done rest signedOut warmup run changeover station controls reps sides setRest hold easyRun finish save; do
    xcrun simctl launch --terminate-running-process "$udid" "$id" -demo "$screen" </dev/null
    sleep 5
    xcrun simctl io "$udid" screenshot "$out/$name-$screen.png" </dev/null
    # Kept first: grep -q ends early, which pipefail would call a failure.
    running=$(xcrun simctl spawn "$udid" launchctl list </dev/null)
    grep -q "$id" <<< "$running" || { echo "::error::The Watch app closed on $screen"; exit 1; }
  done
  # Lime is the one theme with dark words, so it can go wrong by itself.
  for screen in today reps run finish; do
    xcrun simctl launch --terminate-running-process "$udid" "$id" -demo "$screen" -colorTheme lime </dev/null
    sleep 5
    xcrun simctl io "$udid" screenshot "$out/$name-lime-$screen.png" </dev/null
  done
  xcrun simctl shutdown "$udid" </dev/null
done <<< "$watches"
