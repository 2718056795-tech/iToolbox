#!/bin/bash
set -euo pipefail
# Use the release's universal binary and settings on both Intel and Apple Silicon runners.
version=2.49.1
hash=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
cd "$RUNNER_TEMP"
curl --fail --silent --show-error --location --retry 3 --proto '=https' \
    "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip" -o xcodegen.zip
echo "$hash  xcodegen.zip" | shasum -a 256 --check
unzip -q xcodegen.zip
"$PWD/xcodegen/bin/xcodegen" --version
echo "$PWD/xcodegen/bin" >> "$GITHUB_PATH"
