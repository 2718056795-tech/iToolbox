#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
exec > >(tee dist/navigation.log) 2>&1
xcodegen generate --spec ui-tests.yml
phone=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=json.load(sys.stdin)["devices"]
candidates=[d for r in sorted(devices,reverse=True) if ".iOS-" in r for d in devices[r] if d["name"].startswith("iPhone")]
if not candidates: sys.exit("No available iPhone simulator")
print(next((d for d in candidates if d["name"]=="iPhone 15 Pro Max"), candidates[0])["udid"])
')
xcrun simctl list devices | grep "$phone"
xcrun simctl boot "$phone" || xcrun simctl bootstatus "$phone" -b
xcodebuild -project iToolbox.xcodeproj -scheme Navigation \
  -destination "platform=iOS Simulator,id=$phone" -parallel-testing-enabled NO \
  -derivedDataPath build/navigation test
