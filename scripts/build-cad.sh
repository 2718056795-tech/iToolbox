#!/bin/bash
# Prepare an isolated offline scene. No packages or assets are loaded by the app at runtime.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/CADKit build/cad-deps
if ! cmp -s scripts/cad/package-lock.json build/cad-deps/installed.lock ||
    [[ ! -x build/cad-deps/node_modules/.bin/esbuild ]]; then
    cp scripts/cad/package*.json build/cad-deps/
    (cd build/cad-deps && npm ci --ignore-scripts --no-fund --no-audit)
    cp scripts/cad/package-lock.json build/cad-deps/installed.lock
fi
deps="$PWD/build/cad-deps/node_modules"
# Keep Open Cascade separate and unmodified. A local rebuild can be substituted directly.
occt="${ITB_OCCT_DIST:-$deps/occt-import-js/dist}"
cp "$occt"/occt-import-js.{js,wasm} build/CADKit/
cp scripts/cad/index.html build/CADKit/
NODE_PATH="$deps" "$deps/.bin/esbuild" scripts/cad/viewer.js --bundle --minify \
  --platform=browser --format=iife --target=safari17 --outfile=build/CADKit/viewer.js
