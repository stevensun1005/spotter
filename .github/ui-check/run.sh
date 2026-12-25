#!/bin/bash
# Temporary: builds the app against the local synthetic Worker and runs the UI tour in a simulator.
set -uo pipefail
cd "$(dirname "$0")/../.."
export UI_WORK="$PWD/work/ui-check"; OUT="$UI_WORK/out"; mkdir -p "$OUT"
sudo systemsetup -settimezone America/Toronto >/dev/null 2>&1
# The app is checked against the server that is deployed together with it. Only this checkout changes, nothing is committed.
git fetch --quiet --depth 1 origin claude/project-thread-1hcw3m && git checkout --quiet FETCH_HEAD -- cloudflare \
  && git checkout --quiet HEAD -- cloudflare/shared/product-help.json && echo "server from $(git rev-parse --short FETCH_HEAD)"
plutil -replace SpotterWebRelease.origin -string https://localhost:8787 ios/SpotterHealth/Info.plist
(xcodebuild -quiet -project ios/SpotterHealth.xcodeproj -scheme Spotter -sdk iphonesimulator -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath work/ios-derived CODE_SIGNING_ALLOWED=NO build > "$OUT/app-build.log" 2>&1; echo "app build exit $?") &
BUILD=$!
npm --prefix cloudflare ci --silent && npm --prefix cloudflare run build > "$OUT/web-build.log" 2>&1 && .github/ui-check/run-server.sh > "$OUT/server.log" 2>&1
tail -12 "$OUT/server.log" | cut -c1-600
if ! grep -q "^ready " "$OUT/server.log"; then
  echo "--- worker log"; tail -80 "$UI_WORK/worker.log" | cut -c1-400
  echo "--- port"; lsof -nP -iTCP:8787 | head; which openssl; openssl version; node --version; openssl x509 -in "$UI_WORK/cert.pem" -noout -text | head -40
  curl -sv --max-time 10 --cacert "$UI_WORK/cert.pem" https://localhost:8787/api/auth/oauth/status 2>&1 | tail -30
  ps aux | grep -E "wrangler|workerd" | cut -c1-300 | head
  kill $BUILD; exit 1
fi
NODE_EXTRA_CA_CERTS="$UI_WORK/cert.pem" node .github/ui-check/driver.mjs > "$OUT/driver.log" 2>&1 &
(brew list xcodegen >/dev/null 2>&1 || HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen >/dev/null 2>&1
 cd .github/ui-check && xcodegen generate --quiet)
wait $BUILD
grep -nE "error:|warning: unre" "$OUT/app-build.log" | cut -c1-600 | sort -u | head -80
APP=work/ios-derived/Build/Products/Debug-iphonesimulator/Spotter.app
[ -d "$APP" ] || { echo "app build failed"; exit 1; }
xcrun simctl list runtimes | tail -5
xcrun simctl list devices available | grep -E "iOS|iPhone" | head -40
read -r UDID DEVICE_NAME < <(xcrun simctl list devices available -j | python3 -c "
import json,sys
rows=[(r,d) for r,ds in json.load(sys.stdin)['devices'].items() if 'iOS' in r for d in ds if d['name'].startswith('iPhone')]
rows.sort(key=lambda x:x[0],reverse=True)
want=[d for r,d in rows if d['name'].endswith('e')] or [d for r,d in rows if 'Pro' not in d['name'] and 'Air' not in d['name']] or [d for r,d in rows]
print(want[0]['udid'], want[0]['name'])")
echo "device $DEVICE_NAME $UDID"
xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b > /dev/null
xcrun simctl keychain "$UDID" add-root-cert "$UI_WORK/cert.pem"
xcrun simctl install "$UDID" "$APP" && echo installed
xcrun simctl privacy "$UDID" grant photos app.spotter.health
rm -rf /tmp/ui-shots; mkdir -p "$OUT/samples"
# Where the app's main thread spends its time while the flows run.
(for _ in $(seq 1 400); do P=$(pgrep -x Spotter | head -1)
  [ -n "$P" ] && sample "$P" 2 20 -mayDie -file "$OUT/samples/$(date +%H%M%S).txt" >/dev/null 2>&1; sleep 4; done) &
SAMPLER=$!
SHOTS=/tmp/ui-shots xcodebuild test -project .github/ui-check/UICheck.xcodeproj -scheme UICheck -destination "id=$UDID" \
  -derivedDataPath work/ui-derived -resultBundlePath "$OUT/result.xcresult" -only-testing:UICheck/Flows > "$OUT/test.log" 2>&1
kill $SAMPLER 2>/dev/null; python3 .github/ui-check/samples.py "$OUT/samples" | head -500; rm -rf "$OUT/samples"
echo "--- driver"; tail -60 "$OUT/driver.log" | cut -c1-500
cat "$OUT/test.log" | grep -E "error:|Test Case|UICHECK|TEST" | cut -c1-400 | head -400
tail -40 "$UI_WORK/worker.log" > "$OUT/worker-tail.log"; grep -cE " (4|5)[0-9][0-9] " "$UI_WORK/worker.log"
grep -E " (4|5)[0-9][0-9] " "$UI_WORK/worker.log" | sort | uniq -c | head -20
mkdir -p "$OUT/shots"; cp -R /tmp/ui-shots/. "$OUT/shots/" 2>/dev/null; ls -la "$OUT/shots" | head -80
for f in "$OUT"/shots/*.png; do sips -Z 900 -s format jpeg -s formatOptions 40 "$f" --out "${f%.png}.jpg" >/dev/null 2>&1 && rm "$f"; done
for f in "$OUT"/shots/*.txt; do echo "TREE $(basename "$f")"; grep -E "label|identifier|value" "$f" | grep -vE "Key,|Keyboard" | sed 's/0x[0-9a-f]*, //' | cut -c1-220 | head -140; done
# Synthetic screens only. Printed so that they can be read from the job log.
for f in "$OUT"/shots/*.jpg; do echo "IMG-BEGIN $(basename "$f")"; base64 -i "$f" | fold -w 4000; echo "IMG-END"; done
rm -rf "$OUT/result.xcresult"
