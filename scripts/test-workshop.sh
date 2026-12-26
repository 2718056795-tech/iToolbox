#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
exec > >(tee dist/workshop.log) 2>&1
xcodebuild -version
bash scripts/build-whisper.sh iphonesimulator
bash scripts/build-cad.sh
xcodegen generate --spec document-tests.yml
runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json,sys
available = (r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"])
print(max(available, key=lambda r:tuple(map(int,r["version"].split("."))))["identifier"])
')
echo "$runtime"
phone=$(xcrun simctl create "iToolbox Workshop" com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro-Max "$runtime")
trap 'xcrun simctl delete "$phone" || true' EXIT
args=(-project iToolbox.xcodeproj -scheme Workshop -configuration Debug
  -destination "platform=iOS Simulator,id=$phone" -parallel-testing-enabled NO -derivedDataPath build/workshop)
xcodebuild "${args[@]}" build-for-testing
xcrun simctl bootstatus "$phone" -b
result=0
xcodebuild "${args[@]}" test-without-building -resultBundlePath dist/Documents.xcresult || result=$?
xcrun xcresulttool export attachments --path dist/Documents.xcresult --output-path dist/screens
exit "$result"
