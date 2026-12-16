#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tooling/macos.sh build macos --debug --target test/native_playback.dart
fixtures=$(mktemp -d)
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$fixtures"' EXIT
mkdir "$fixtures/media"
printf '[sample]\ntype = alias\nremote = %s\n' "$fixtures" > "$fixtures/profile.conf"
ffmpeg -v error -f lavfi -i anullsrc=r=48000:cl=stereo -t 16 "$fixtures/media/clip.wav"
ffmpeg -v error -f lavfi -i testsrc2=size=640x360 -frames:v 1 "$fixtures/media/photo.png"
ffmpeg -v error -f lavfi -i testsrc2=size=640x360:rate=24 -t 16 -c:v libx264 -preset ultrafast "$fixtures/media/clip.mp4"
R2DRIVE_FIXTURES="$fixtures" apps/desktop/build/macos/Build/Products/Debug/r2drive.app/Contents/MacOS/r2drive
