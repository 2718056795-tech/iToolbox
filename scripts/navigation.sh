#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
exec > >(tee dist/navigation.log) 2>&1
# Only the isolated simulator test app exposes its synthetic Documents folder.
mkdir -p build
cp Config/App.plist build/PickerSim.plist
plutil -insert UIFileSharingEnabled -bool true build/PickerSim.plist
plutil -insert LSSupportsOpeningDocumentsInPlace -bool true build/PickerSim.plist
xcodegen generate --spec ui-tests.yml

# A dedicated phone avoids stale Files locations, existing documents and other
# apps with the same display name. Delete only the simulator created here.
runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json,sys
available = [r for r in json.load(sys.stdin)["runtimes"]
             if r.get("isAvailable") and ".iOS-" in r["identifier"]]
if not available: sys.exit("No available iOS simulator runtime")
def priority(runtime):
    version = tuple(int(n) for n in runtime["version"].split("."))
    return version[0] == 26, version
print(max(available, key=priority)["identifier"])
')
phone=$(xcrun simctl create "iPhone 15 Pro Max" com.apple.CoreSimulator.SimDeviceType.iPhone-15-Pro-Max "$runtime")
trap 'xcrun simctl delete "$phone" || true' EXIT
xcrun simctl list devices | grep "$phone"
# Keep simulator boot and Swift compilation from competing for the runner's memory.
test_args=(-project iToolbox.xcodeproj -scheme Navigation -configuration Debug
    -destination "platform=iOS Simulator,id=$phone" -parallel-testing-enabled NO
    -derivedDataPath build/navigation)
xcodebuild "${test_args[@]}" build-for-testing
python3 - <<'PYTHON'
import plistlib
with open("build/navigation/Build/Products/Debug-iphonesimulator/iToolbox.app/Info.plist", "rb") as source:
    app = plistlib.load(source)
assert app["CFBundleIdentifier"].endswith(".picker"), "Expected a separate test container"
assert app["UIFileSharingEnabled"] and app["LSSupportsOpeningDocumentsInPlace"]
PYTHON
xcrun simctl bootstatus "$phone" -b
xcodebuild "${test_args[@]}" test-without-building
