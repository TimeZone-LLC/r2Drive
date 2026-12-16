#!/bin/sh
# Explicitly validates with Apple. Never submits a build to App Review.
set -eu
if [ "$#" -ne 2 ] || [ ! -d "$1" ] || ! printf '%s\n' "$2" | grep -Eq '^[A-Z0-9]{10}$'; then
  echo "Usage: $0 path/to/r2Drive.xcarchive APPLE_TEAM_ID" >&2
  exit 2
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
archive=$(cd "$1" && pwd)
app="$archive/Products/Applications/r2drive.app"
for info in "$archive/Info.plist" "$app/Contents/Info.plist"; do
  prefix=''
  if [ "$info" = "$archive/Info.plist" ]; then prefix=ApplicationProperties.; fi
  if [ "$(plutil -extract "${prefix}CFBundleIdentifier" raw "$info")" != art.arcane.r2drive ]; then
    echo "Expected the r2Drive Mac App Store archive" >&2
    exit 1
  fi
done
codesign --verify --deep --strict "$app"
test -x "$app/Contents/MacOS/rclone"
cd "$(dirname "$0")/.."
mkdir -p dist/apple
out=$(mktemp -d "$PWD/dist/apple/validate.XXXXXX")
python3 - "$out/Options.plist" "$2" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "wb") as stream:
    plistlib.dump({
        "teamID": sys.argv[2],
        "method": "validation",
        "destination": "upload",
        "signingStyle": "automatic",
        "uploadSymbols": False,
        "manageAppVersionAndBuildNumber": False,
    }, stream)
PY
# The output directory stays private. Xcode must create readable files inside
# the signed installer even when the caller uses a restrictive umask.
umask 022
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/result" \
  -exportOptionsPlist "$out/Options.plist" -allowProvisioningUpdates
