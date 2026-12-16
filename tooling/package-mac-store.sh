#!/bin/sh
# Local sandbox preview or an archive for subsequent Xcode distribution.
set -eu
# Files in the installed application must be readable by regular users.
umask 022
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
case "${1:-}" in
  '') out=dist/apple/preview ;;
  --archive) out=dist/apple/archives ;;
  *) echo "Usage: $0 [--archive]" >&2; exit 2 ;;
esac
mkdir -p "$out"
stage=$(mktemp -d "$out/.package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
if [ "${1:-}" = --archive ]; then
  tooling/macos.sh build macos --release --config-only --build-name=1.0 --dart-define=R2DRIVE_MAC_STORE=true
  archive="$stage/r2Drive.xcarchive"
  # Native asset hooks may run without DEVELOPER_DIR. Keep both SDK
  # discovery workarounds local to this invocation of xcodebuild.
  mkdir "$stage/bin"
  cat >"$stage/bin/xcode-select" <<'SH'
#!/bin/sh
cat "$(dirname "$0")/developer-dir"
SH
  printf '%s\n' "$DEVELOPER_DIR" >"$stage/bin/developer-dir"
  cp tooling/macos-sdk-probe.sh "$stage/bin/xcrun"
  chmod +x "$stage/bin/xcode-select" "$stage/bin/xcrun"
  PATH="$PWD/$stage/bin:$PATH" xcodebuild archive -quiet \
    -workspace apps/desktop/macos/Runner.xcworkspace -scheme Runner \
    -configuration Release -destination 'generic/platform=macOS' \
    -archivePath "$PWD/$archive" -derivedDataPath "$PWD/dist/apple/DerivedData" \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' COMPILER_INDEX_STORE_ENABLE=NO
  app="$archive/Products/Applications/r2drive.app"
  plutil -replace ApplicationProperties.CFBundleIdentifier -string art.arcane.r2drive "$archive/Info.plist"
  plutil -replace ApplicationProperties.CFBundleShortVersionString -string 1.0 "$archive/Info.plist"
  plutil -replace Name -string r2Drive "$archive/Info.plist"
else
  tooling/macos.sh build macos --release --build-name=1.0 --dart-define=R2DRIVE_MAC_STORE=true
  app="$stage/r2Drive.app"
  ditto apps/desktop/build/macos/Build/Products/Release/r2drive.app "$app"
fi
python3 tooling/bundle.py "$app/Contents/MacOS"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp apps/desktop/macos/Native-Notices.txt "$app/Contents/Resources/"
samples="$app/Contents/Resources/Sample Drive"
mkdir "$samples"
for name in 'Arpeggio.m4a' 'Color bars.mp4' 'Read me.txt' 'Sunset.jpg' 'Sunset.pdf'; do
  test ! -L "apps/desktop/samples/$name"
  cp "apps/desktop/samples/$name" "$samples/"
done
info="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string art.arcane.r2drive "$info"
# Flutter expands the marketing version to 1.0.0. Match the App Store record.
plutil -replace CFBundleShortVersionString -string 1.0 "$info"
plutil -replace CFBundleName -string r2Drive "$info"
plutil -replace CFBundleDisplayName -string r2Drive "$info"
plutil -replace NSHumanReadableCopyright -string 'Copyright © 2026 Arcane Arts Inc.' "$info"
plutil -replace LSApplicationCategoryType -string public.app-category.utilities "$info"

runner=apps/desktop/macos/Runner
helper="$app/Contents/MacOS/rclone"
for framework in "$app"/Contents/Frameworks/*.framework; do
  codesign --force --sign - "$framework"
done
codesign --force --sign - --entitlements "$runner/StoreHelper.entitlements" "$helper"
codesign --force --sign - --entitlements "$runner/Store.entitlements" "$app"
codesign --verify --deep --strict "$app"
python3 - "$app" "$helper" "$runner" <<'PY'
from pathlib import Path
import plistlib
import subprocess
import sys

app, helper, runner = map(Path, sys.argv[1:])
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
if info["CFBundleIdentifier"] != "art.arcane.r2drive":
    raise SystemExit("Unexpected store identifier")
if info["CFBundleShortVersionString"] != "1.0":
    raise SystemExit("Expected Store marketing version 1.0")
for binary, name in ((app, "Store"), (helper, "StoreHelper")):
    actual = subprocess.check_output(["codesign", "-d", "--entitlements", "-", "--xml", binary])
    expected = plistlib.loads((runner / (name + ".entitlements")).read_bytes())
    if not expected.get("com.apple.security.app-sandbox") or plistlib.loads(actual) != expected:
        raise SystemExit(f"Unexpected entitlements on {binary.name}")
for path in (app / "Contents").rglob("*"):
    if not path.is_symlink() and not path.stat().st_mode & 0o004:
        raise SystemExit(f"Package member is not publicly readable: {path.name}")
    if path.is_dir() and not path.stat().st_mode & 0o001:
        raise SystemExit(f"Cannot traverse package directory: {path.name}")
    if path.is_file() and not path.is_symlink() and path.stat().st_mode & 0o111:
        if subprocess.check_output(["file", "-b", path]).startswith(b"Mach-O"):
            for arch in ("arm64", "x86_64"):
                subprocess.run(["lipo", path, "-verify_arch", arch], check=True)
PY
if [ "${1:-}" = --archive ]; then
  target="$out/r2Drive-$(date -u +%Y%m%d-%H%M%S).xcarchive"
  test ! -e "$target"
  mv "$archive" "$target"
  echo "Archive for Xcode distribution signing: $target"
  exit 0
fi
if [ -e "$out/r2Drive.app" ]; then
  mv "$out/r2Drive.app" "$stage/previous.app"
fi
if ! mv "$app" "$out/r2Drive.app"; then
  if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$out/r2Drive.app"; fi
  exit 1
fi
echo "Ad hoc sandbox preview only, in $out/r2Drive.app"
