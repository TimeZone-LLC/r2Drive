#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
team="${R2DRIVE_MAC_DEVELOPMENT_TEAM:-}"
if [ -z "$team" ] && [ -f .r2drive-macos-team ]; then
  team=$(cat .r2drive-macos-team)
  test -n "$team" || { echo 'Empty .r2drive-macos-team' >&2; exit 1; }
fi
if [ -n "$team" ] && ! printf '%s\n' "$team" | grep -Eq '^[A-Z0-9]{10}$'; then
  echo 'Expected a ten-character Apple development team ID.' >&2
  exit 1
fi
tooling/macos.sh build macos --release
out="${R2DRIVE_OUTPUT_DIR:-dist}"
mkdir -p "$out"
stage=$(mktemp -d "$out/.package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/r2Drive.app"
ditto apps/desktop/build/macos/Build/Products/Release/r2drive.app "$app"
python3 tooling/bundle.py "$app/Contents/MacOS"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp apps/desktop/macos/Native-Notices.txt "$app/Contents/Resources/"
codesign --force --sign - "$app/Contents/MacOS/rclone"
codesign --deep --force --sign - --entitlements apps/desktop/macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"
if [ -n "$team" ]; then
  python3 tooling/sign_macos.py "$app" "$team"
  app="$stage/development/r2Drive.app"
else
  echo 'Ad hoc preview. Rebuilding can cause another Keychain prompt.' >&2
fi
# A universal runner with a thin helper or plugin still fails on the other CPU.
find "$app/Contents" -type f -exec sh -ec '
  for path do
    case "$(file -b "$path")" in
      Mach-O*) lipo "$path" -verify_arch arm64
               lipo "$path" -verify_arch x86_64 ;;
    esac
  done
' sh {} +
"$app/Contents/MacOS/rclone" version
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/r2Drive-macOS.zip"
(cd "$stage" && shasum -a 256 r2Drive-macOS.zip > r2Drive-macOS.zip.sha256)
# Avoid merging old plugins into the new bundle on repeated local builds.
if [ -e "$out/r2Drive.app" ]; then
  mv "$out/r2Drive.app" "$stage/previous.app"
fi
if ! mv "$app" "$out/r2Drive.app"; then
  if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$out/r2Drive.app"; fi
  exit 1
fi
mv "$stage"/r2Drive-macOS.zip* "$out/"
