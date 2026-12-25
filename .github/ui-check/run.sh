#!/bin/bash
# Temporary: builds the app against the local synthetic Worker and runs the UI tour in a simulator.
set -uo pipefail
cd "$(dirname "$0")/../.."
export UI_WORK="$PWD/work/ui-check"; OUT="$UI_WORK/out"; mkdir -p "$OUT"
sudo systemsetup -settimezone America/Toronto >/dev/null 2>&1
(npm --prefix cloudflare ci --silent && npm --prefix cloudflare run build > "$OUT/web-build.log" 2>&1 && .github/ui-check/run-server.sh > "$OUT/server.log" 2>&1; tail -3 "$OUT/server.log") &
SERVER=$!
plutil -replace SpotterWebRelease.origin -string https://localhost:8787 ios/SpotterHealth/Info.plist
(brew list xcodegen >/dev/null 2>&1 || HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen >/dev/null 2>&1
 cd .github/ui-check && xcodegen generate --quiet)
xcodebuild -quiet -project ios/SpotterHealth.xcodeproj -scheme Spotter -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath work/ios-derived CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error|warning: unre|BUILD" | head -40
APP=work/ios-derived/Build/Products/Debug-iphonesimulator/Spotter.app
[ -d "$APP" ] || { echo "app build failed"; exit 1; }
wait $SERVER
xcrun simctl list runtimes | tail -5
DEVICE_NAME="${UI_DEVICE:-iPhone SE (3rd generation)}"
UDID=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
rows=[(r,d) for r,ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds]
want=[d['udid'] for r,d in sorted(rows,key=lambda x:x[0],reverse=True) if d['name']=='$DEVICE_NAME']
print(want[0] if want else '')")
if [ -z "$UDID" ]; then
  RUNTIME=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; print([r['identifier'] for r in json.load(sys.stdin)['runtimes'] if r['platform']=='iOS' and r['isAvailable']][-1])")
  UDID=$(xcrun simctl create uicheck "$DEVICE_NAME" "$RUNTIME")
fi
echo "device $DEVICE_NAME $UDID"
xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b > /dev/null
xcrun simctl keychain "$UDID" add-root-cert "$UI_WORK/cert.pem"
xcrun simctl install "$UDID" "$APP" && echo installed
xcrun simctl privacy "$UDID" grant photos app.spotter.health
rm -rf /tmp/ui-shots
SHOTS=/tmp/ui-shots xcodebuild test -project .github/ui-check/UICheck.xcodeproj -scheme UICheck -destination "id=$UDID" \
  -derivedDataPath work/ui-derived -resultBundlePath "$OUT/result.xcresult" ${UI_ONLY:+$UI_ONLY} > "$OUT/test.log" 2>&1
grep -E "error:|Test Case|UICHECK|TEST" "$OUT/test.log" | cut -c1-400 | head -300
tail -40 "$UI_WORK/worker.log" > "$OUT/worker-tail.log"; grep -cE " (4|5)[0-9][0-9] " "$UI_WORK/worker.log"
grep -E " (4|5)[0-9][0-9] " "$UI_WORK/worker.log" | sort | uniq -c | head -20
mkdir -p "$OUT/shots"; cp -R /tmp/ui-shots/. "$OUT/shots/" 2>/dev/null; ls -la "$OUT/shots" | head -80
for f in "$OUT"/shots/*.png; do sips -Z 1000 -s format jpeg -s formatOptions 60 "$f" --out "${f%.png}.jpg" >/dev/null 2>&1 && rm "$f"; done
rm -rf "$OUT/result.xcresult"
