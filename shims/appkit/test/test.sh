#!/bin/bash
# Tests the on-screen controls (shims/appkit/spcontrols.m): the real AppKit shim in an app of our own, with no
# game, given made-up touches in an iOS simulator.
#   shims/appkit/test/test.sh [ipad|iphone]    ipad by default
# It makes a simulator of the newest iOS runtime and deletes it afterwards. The result, and a screenshot of the
# controls where they start, go in build/controls-test/.
set -euo pipefail
cd "$(dirname "$0")/../../.."
FAMILY=${1:-ipad}
case $FAMILY in
  ipad) PRODUCT=iPad ;;
  iphone) PRODUCT=iPhone ;;
  *) echo "usage: $0 [ipad|iphone]" >&2; exit 1 ;;
esac
OUT=$PWD/build/controls-test
APP=$OUT/ControlsTest.app
ID=local.slashplayed.controls-test
rm -rf "$APP" && mkdir -p "$APP"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -fobjc-arc -fmodules \
  -fmodules-cache-path="$OUT/modules" -O1 -Wno-objc-root-class shims/appkit/test/controls.m \
  -framework UIKit -framework Foundation -framework QuartzCore -o "$APP/ControlsTest"
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleExecutable</key><string>ControlsTest</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>26.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
</dict></plist>
PLIST
codesign -f -s - "$APP"

read -r RUNTIME TYPE < <(xcrun simctl list runtimes -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable") and ".iOS-" in r["identifier"]]
if not found: sys.exit("no iOS simulator runtime: install one in Xcode > Settings > Components")
newest = max(found, key=lambda r: tuple(map(int, r["version"].split("."))))
types = [d["identifier"] for d in newest["supportedDeviceTypes"] if d.get("productFamily") == sys.argv[1]]
if not types: sys.exit("the newest iOS runtime has no " + sys.argv[1])
print(newest["identifier"], types[0])' "$PRODUCT")
SIM=$(xcrun simctl create "Slashplayed controls test" "$TYPE" "$RUNTIME")
trap 'xcrun simctl shutdown "$SIM" >/dev/null 2>&1 || true; xcrun simctl delete "$SIM" >/dev/null 2>&1 || true' EXIT
echo "testing on $TYPE, $RUNTIME" >&2
xcrun simctl bootstatus "$SIM" -b >/dev/null
xcrun simctl install "$SIM" "$APP"
DATA=$(xcrun simctl get_app_container "$SIM" "$ID" data)
xcrun simctl launch "$SIM" "$ID" >/dev/null
for ((i = 0; i < 90; i++)); do
  [[ -f $DATA/Documents/result.txt ]] && break
  sleep 1
done
xcrun simctl io "$SIM" screenshot "$OUT/$FAMILY.png" >/dev/null 2>&1 || echo "no screenshot" >&2
[[ -f $DATA/Documents/result.txt ]] || { echo "no result after 90 s: the test app crashed or hung" >&2; exit 1; }
cp "$DATA/Documents/result.txt" "$OUT/$FAMILY.txt"
cat "$OUT/$FAMILY.txt"; echo
grep -q '^PASS' "$OUT/$FAMILY.txt"
