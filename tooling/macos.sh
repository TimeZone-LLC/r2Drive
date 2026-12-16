#!/bin/sh
set -eu
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# sodium's build hook uses xcode-select instead of xcrun. Keep this override local.
dir=$(mktemp -d)
trap 'rm -f "$dir/xcode-select"; rmdir "$dir"' EXIT
printf '%s\n' '#!/bin/sh' "echo '$DEVELOPER_DIR'" >"$dir/xcode-select"
chmod +x "$dir/xcode-select"
export PATH="$dir:$PATH"
cd "$(dirname "$0")/../apps/desktop"
flutter "$@"
