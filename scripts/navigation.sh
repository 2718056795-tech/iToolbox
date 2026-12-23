#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
exec > >(tee dist/navigation.log) 2>&1
xcodegen generate --spec ui-tests.yml
phone=$(xcrun simctl list devices available -j | python3 -c '
import json,subprocess,sys
devices=json.load(sys.stdin)["devices"]
runtimes=[r for r in sorted(devices, reverse=True) if ".iOS-" in r and any(d["name"].startswith("iPhone") for d in devices[r])]
candidates=[d for r in runtimes for d in devices[r] if d["name"].startswith("iPhone")]
if not candidates: sys.exit("No available iPhone simulator")
target="iPhone 15 Pro Max"
phone=next((d["udid"] for d in candidates if d["name"]==target), None)
if not phone:
    created=subprocess.run(["xcrun","simctl","create",target,"com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro-Max",runtimes[0]],
                           stdout=subprocess.PIPE, text=True)
    if created.returncode==0: phone=created.stdout.strip()
print(phone or candidates[0]["udid"])
')
xcrun simctl list devices | grep "$phone"
# Keep simulator boot and Swift compilation from competing for the runner's memory.
test_args=(-project iToolbox.xcodeproj -scheme Navigation
    -destination "platform=iOS Simulator,id=$phone" -parallel-testing-enabled NO
    -derivedDataPath build/navigation)
xcodebuild "${test_args[@]}" build-for-testing
xcrun simctl boot "$phone" || xcrun simctl bootstatus "$phone" -b
xcodebuild "${test_args[@]}" test-without-building
