#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
dart pub get --enforce-lockfile
npm ci
node --test drop.test.js
cp web/* build/
./node_modules/.bin/esbuild cloud.js --bundle --minify --outfile=build/cloud.js
dart compile js -O2 --no-source-maps lib/main.dart -o build/main.js
