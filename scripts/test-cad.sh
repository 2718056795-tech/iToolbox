#!/bin/bash
# Run after build-cad.sh. Use the same Three.js and the exact packaged OCCT binary.
set -euo pipefail
cd "$(dirname "$0")/.."
export NODE_PATH="$PWD/build/cad-deps/node_modules"
for suite in scripts/cad/*.test.mjs; do
    node "$suite"
done
