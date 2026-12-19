#!/bin/bash
# The iPhone and iPad app as an unsigned .ipa, for LiveContainer, or a sideloader such as SideStore or
# AltStore. Whichever imports it signs it, so nothing here needs a team, a certificate, or a profile.
#
#   scripts/release/ipa.sh <resources> <out.ipa> [bundle ID]
#
# <resources> is what device-kit.sh takes: bundle-resources.sh's --build output, or a built companion's
# Contents/Resources. The app is device-kit.sh's, unchanged but for its bundle ID, so there's no other list of
# the app's files to keep in step. The JIT helper stays in PlugIns/: a sideloader installs it, and LiveContainer
# runs it only with its Helper Process Support on (otherwise StikDebug services the prepare; spjit.m skips the
# helper once a debugger is attached). Holds no game and nothing of Blizzard's. Needs macOS, as device-kit.sh does.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "ipa: $*" >&2; exit 1; }
[ $# -eq 2 ] || [ $# -eq 3 ] || die "usage: $0 <resources dir> <out.ipa> [bundle ID]"
RES=$1
OUT=$2
ID=${3:-com.strawdynamics.slashplayed}
[[ $ID =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || die "not a bundle ID: $ID"

WORK=$(mktemp -d -t sp-ipa)
trap 'rm -rf "$WORK"' EXIT
"$ROOT/scripts/release/device-kit.sh" "$RES" "$WORK/kit.zip"
unzip -q "$WORK/kit.zip" 'ios/Slashplayed.app/*' -d "$WORK" || die "no ios/Slashplayed.app in the device kit"
mkdir "$WORK/Payload"
mv "$WORK/ios/Slashplayed.app" "$WORK/Payload/"
APP=$WORK/Payload/Slashplayed.app

# The helper's ID has to be the app's plus .helper: spapple.m and spjit.m work it out that way.
plutil -replace CFBundleIdentifier -string "$ID" "$APP/Info.plist"
plutil -replace CFBundleIdentifier -string "$ID.helper" "$APP/PlugIns/SPJitHelper.appex/Info.plist"
for f in "$APP/Info.plist" "$APP/PlugIns/SPJitHelper.appex/Info.plist"; do
  plutil -lint -s "$f" || die "$f isn't a valid plist"
  if grep -q '@[A-Z_]*@' "$f"; then die "$f has a placeholder left"; fi
done
chmod +x "$APP/slashplayed" "$APP/PlugIns/SPJitHelper.appex/SPJitHelper"

mkdir -p "$(dirname "$OUT")"
OUT=$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")
rm -f "$OUT"
(cd "$WORK" && zip -X -r -q "$OUT" Payload) || die "zip failed"
echo "ipa ($ID): $OUT ($(stat -f %z "$OUT") bytes, SHA-256 $(shasum -a 256 "$OUT" | cut -d' ' -f1))" >&2
