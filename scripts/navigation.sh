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
# Grant add-only Photos access solely to this test bundle on the fresh phone.
# The app uses its normal PhotoKit transaction and cannot read the library.
appPath=build/navigation/Build/Products/Debug-iphonesimulator/iToolbox.app
bid=$(plutil -extract CFBundleIdentifier raw -o - "$appPath/Info.plist")
[[ "$bid" == *.picker ]]
xcrun simctl install "$phone" "$appPath"
xcrun simctl privacy "$phone" grant photos-add "$bid"
started=$(date '+%Y-%m-%d %H:%M:%S')
test_status=0
xcodebuild "${test_args[@]}" test-without-building || test_status=$?

# Read only this disposable simulator and test interval before the EXIT trap.
# Keep raw system messages in memory. File services may include paths, tokens
# and URLs, so emit only predefined reason buckets or known domain/code pairs.
python3 - "$phone" "$started" <<'PYTHON' || echo "Picker diagnostics unavailable"
import collections, json, re, subprocess, sys

predicate = """
(subsystem == "tech.itoolbox.dev.import" AND category == "Flow") OR
((messageType == error OR messageType == fault) AND
 (process == "fileproviderd" OR process == "DocumentManagerService" OR
  subsystem BEGINSWITH[c] "com.apple.FileProvider" OR
  subsystem BEGINSWITH[c] "com.apple.DocumentManager"))
"""
command = ["xcrun", "simctl", "spawn", sys.argv[1], "log", "show",
           "--start", sys.argv[2], "--style", "ndjson", "--info", "--debug",
           "--predicate", " ".join(predicate.split())]
try:
    logs = subprocess.run(command, check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60)
except (OSError, subprocess.SubprocessError):
    sys.exit("Could not query simulator import diagnostics")

print("Simulator import events (tech.itoolbox.dev.import / Flow):")
events = 0
failures = collections.Counter()
domains = re.compile(r"\b(NSCocoaErrorDomain|NSFileProviderErrorDomain|NSPOSIXErrorDomain|"
                     r"NSURLErrorDomain|NSOSStatusErrorDomain)\s+Code=(-?\d{1,7})\b")
causes = {"timeout": r"timed?\s*out", "permission": r"denied|permission|not permitted|sandbox",
          "interrupted": r"invalidat|interrupt|disconnect|terminat|crash",
          "missing": r"no such file|not found|does not exist", "unavailable": r"unavailable|offline"}
for line in logs.stdout.splitlines():
    try:
        item = json.loads(line)
    except (ValueError, UnicodeError):
        continue
    if not isinstance(item, dict) or not isinstance(item.get("eventMessage"), str):
        continue
    message = item["eventMessage"].strip()
    if item.get("subsystem") == "tech.itoolbox.dev.import":
        if item.get("category") != "Flow" or not re.fullmatch(r"ITB_PICKER [a-z][a-z-]{0,63}", message):
            continue
        stamp = re.search(r"\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?", str(item.get("timestamp", "")))
        print(stamp.group() if stamp else "-", message)
        events += 1
    elif item.get("messageType") in ("Error", "Fault"):
        code = domains.search(message)
        if code:
            reason = ":".join(code.groups())
        else:
            reason = next((key for key, pattern in causes.items() if re.search(pattern, message, re.I)), "other")
        failures[reason] += 1
print("Import event count:", events)
print("File service errors:", dict(failures.most_common(8)))
PYTHON
exit "$test_status"
