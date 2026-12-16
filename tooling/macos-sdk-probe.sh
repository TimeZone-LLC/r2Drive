#!/bin/sh
# Dart probes iOS SDKs even during a macOS archive. Xcode interprets
# xcrun's optional lookup diagnostics as fatal script errors.
case "$*" in
    '--sdk iphoneos --show-sdk-path'|'--sdk iphonesimulator --show-sdk-path')
        if path=$(/usr/bin/xcrun "$@" 2>/dev/null); then
            echo "$path"
        else
            echo "Optional SDK $2 cannot be located" >&2
            exit 1
        fi
        ;;
    *) exec /usr/bin/xcrun "$@" ;;
esac
