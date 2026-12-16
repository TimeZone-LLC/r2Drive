#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
  ''|--store) ;;
  *) echo "Usage: $0 [--store]" >&2; exit 2 ;;
esac
work=$(mktemp -d)
fixtures="$work/fixtures"
server=''
cleanup() {
  if [ -n "$server" ]; then
    kill "$server" 2>/dev/null || :
    wait "$server" 2>/dev/null || :
  fi
  rm -rf "$work"
  tooling/macos.sh build macos --config-only --release --target=lib/main.dart >/dev/null
}
trap cleanup EXIT
mkdir -p "$fixtures/media"
ffmpeg -v error -f lavfi -i anullsrc=r=48000:cl=stereo -t 16 "$fixtures/media/clip.wav"
ffmpeg -v error -f lavfi -i testsrc2=size=640x360 -frames:v 1 "$fixtures/media/photo.png"
ffmpeg -v error -f lavfi -i testsrc2=size=640x360:rate=24 -t 16 -c:v libx264 -preset ultrafast "$fixtures/media/clip.mp4"
products=apps/desktop/build/macos/Build/Products
if [ "${1:-}" = --store ]; then
  rclone serve s3 "$fixtures" --config= --addr 127.0.0.1:0 --auth-key example,example-secret >"$work/server.log" 2>&1 &
  server=$!
  port=$(python3 - "$work/server.log" <<'PY'
import pathlib, re, sys, time
for _ in range(100):
    m = re.search(r'http://127\.0\.0\.1:(\d+)', pathlib.Path(sys.argv[1]).read_text())
    if m:
        print(m[1])
        break
    time.sleep(.1)
else:
    sys.exit("Local S3 fixture failed to start")
PY
  )
  tooling/macos.sh build macos --release --target=test/native_playback.dart \
    --dart-define=R2DRIVE_MAC_STORE=true --dart-define=FIXTURE_PORT="$port"
  app="$work/Smoke.app"
  ditto "$products/Release/r2drive.app" "$app"
  ditto apps/desktop/samples "$app/Contents/Resources/Sample Drive"
  plutil -replace CFBundleIdentifier -string art.arcane.r2drive.sandboxcheck "$app/Contents/Info.plist"
  python3 tooling/bundle.py "$app/Contents/MacOS"
  runner=apps/desktop/macos/Runner
  codesign --force --sign - --entitlements "$runner/StoreHelper.entitlements" "$app/Contents/MacOS/rclone"
  codesign --force --sign - --entitlements "$runner/Store.entitlements" "$app"
  codesign --verify --deep --strict "$app"
  "$app/Contents/MacOS/r2drive"
else
  printf '[sample]\ntype = alias\nremote = %s\n' "$fixtures" > "$fixtures/profile.conf"
  tooling/macos.sh build macos --debug --target test/native_playback.dart
  R2DRIVE_FIXTURES="$fixtures" "$products/Debug/r2drive.app/Contents/MacOS/r2drive"
fi
