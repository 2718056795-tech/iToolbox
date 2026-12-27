#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
exec > >(tee dist/navigation.log) 2>&1
suite=${1:-all}
case "$suite" in
    imports|layout|navigation|documents|media|all) ;;
    *) echo "Unknown simulator suite" >&2; exit 2 ;;
esac
# Only the sample publisher exposes its synthetic Documents folder.
mkdir -p build/ImportSamples
for file in 01-Pages.pdf 02-Scan.pdf 03-Word.docx 04-Windows.txt; do
    unzip -p Docs/ImportCheck.zip "$file" > "build/ImportSamples/$file"
    test -s "build/ImportSamples/$file"
done
unzip -p Docs/Check0312.zip 02-Coast.zmx > build/ImportSamples/05-Zemax.zmx
unzip -p Docs/Check0312.zip 03-Coast.seq > build/ImportSamples/06-CodeV.seq
unzip -p Docs/WorkshopCheck.zip 05-transparent.png > build/ImportSamples/07-Transparent.png
test -s build/ImportSamples/07-Transparent.png
test -s build/ImportSamples/05-Zemax.zmx
test -s build/ImportSamples/06-CodeV.seq
sample_creation=${ITB_SAMPLE_CREATION:-individual}
case "$sample_creation" in
    individual|folder|files-unzip) ;;
    *) echo "Unsupported Files sample mode" >&2; exit 2 ;;
esac
if [[ "$sample_creation" == files-unzip && ( "$suite" == imports || "$suite" == all ) ]]; then
    # No extra entries, Finder metadata or parent directory. The zip and the
    # individual samples are test-only resources of the independent provider.
    python3 - <<'PYTHON'
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
root = Path("build/ImportSamples")
names = ("01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
         "05-Zemax.zmx", "06-CodeV.seq", "07-Transparent.png")
with ZipFile(root / "ImportCheck.zip", "w", compression=ZIP_DEFLATED) as z:
    for name in names:
        z.writestr(name, (root / name).read_bytes())
with ZipFile(root / "ImportCheck.zip") as z:
    assert tuple(z.namelist()) == names and z.testzip() is None
PYTHON
fi
cp Config/App.plist build/FilesSource.plist
# Only the app under test should register the optical file types.
plutil -remove UTImportedTypeDeclarations build/FilesSource.plist
plutil -replace CFBundleDisplayName -string ITBFiles build/FilesSource.plist
plutil -insert UIFileSharingEnabled -bool true build/FilesSource.plist
plutil -insert LSSupportsOpeningDocumentsInPlace -bool true build/FilesSource.plist
bash scripts/build-whisper.sh iphonesimulator
bash scripts/build-cad.sh
xcodegen generate --spec ui-tests.yml

# A dedicated phone avoids stale Files locations, existing documents and other
# apps with the same display name. Delete only the simulator created here.
xcodebuild -version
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
echo "Simulator runtime: $runtime"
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
from pathlib import Path
with open("build/navigation/Build/Products/Debug-iphonesimulator/iToolbox.app/Info.plist", "rb") as source:
    app = plistlib.load(source)
assert app["CFBundleIdentifier"].endswith(".picker"), "Expected a separate test container"
assert not app.get("UIFileSharingEnabled")
with open("build/navigation/Build/Products/Debug-iphonesimulator/ITBFiles.app/Info.plist", "rb") as source:
    publisher = plistlib.load(source)
assert publisher["CFBundleIdentifier"].endswith(".fixtures")
assert publisher["UIFileSharingEnabled"] and publisher["LSSupportsOpeningDocumentsInPlace"]
assert app["UTImportedTypeDeclarations"] and not publisher.get("UTImportedTypeDeclarations")
bundled = Path("build/navigation/Build/Products/Debug-iphonesimulator/ITBFiles.app/ImportSamples")
for sample in Path("build/ImportSamples").iterdir():
    if not sample.name.startswith("."):
        assert (bundled / sample.name).read_bytes() == sample.read_bytes(), "Publisher bundle sample mismatch"
PYTHON
xcrun simctl bootstatus "$phone" -b
# Grant add-only Photos access solely to this test bundle on the fresh phone.
# The app uses its normal PhotoKit transaction and cannot read the library.
appPath=build/navigation/Build/Products/Debug-iphonesimulator/iToolbox.app
bid=$(plutil -extract CFBundleIdentifier raw -o - "$appPath/Info.plist")
[[ "$bid" == *.picker ]]
xcrun simctl install "$phone" "$appPath"
xcrun simctl privacy "$phone" grant photos-add "$bid"
filter_args=()
if [[ "$suite" == imports || "$suite" == all ]]; then
    provider=build/navigation/Build/Products/Debug-iphonesimulator/ITBFiles.app
    providerID=$(plutil -extract CFBundleIdentifier raw -o - "$provider/Info.plist")
    [[ "$providerID" == *.fixtures ]]
    xcrun simctl install "$phone" "$provider"
    if [[ "$sample_creation" == files-unzip ]]; then
        echo 'System Files creates the directory and items by extracting a verified ZIP'
        xcrun simctl launch "$phone" "$providerID" -publish-zip
        container=$(xcrun simctl get_app_container "$phone" "$providerID" data)
        python3 - "$container" <<'PYTHON'
from pathlib import Path
import sys, time
root = Path(sys.argv[1])
for attempt in range(120):
    if (root / "tmp/unpack-ready").is_file():
        break
    time.sleep(.5)
else:
    raise SystemExit("The ZIP publisher did not confirm publication")
archive = root / "Documents/ImportCheck.zip"
assert archive.read_bytes() == Path("build/ImportSamples/ImportCheck.zip").read_bytes()
assert not (root / "Documents/ImportCheck").exists()
PYTHON
        xcrun simctl terminate "$phone" "$providerID"
        xcodebuild "${test_args[@]}" test-without-building -only-testing:NavigationTests/FilesSetupTests/testUnpackSamples
        xcrun simctl launch "$phone" "$providerID" -finish-unzip
    elif [[ "$sample_creation" == individual ]]; then
        echo 'Independent provider writes each file at its final URL'
        xcrun simctl launch "$phone" "$providerID" -publish-at-destination
    else
        echo 'Independent provider moves a complete folder'
        xcrun simctl launch "$phone" "$providerID"
    fi
    container=$(xcrun simctl get_app_container "$phone" "$providerID" data)
    [[ -n "$container" && -d "$container/Documents" ]]
    python3 - "$container" <<'PYTHON'
from pathlib import Path
import sys, time
container = Path(sys.argv[1])
directory = container / "Documents" / "ImportCheck"
ready = container / "tmp" / "import-ready"
files = {file.name: file.read_bytes() for file in Path("build/ImportSamples").iterdir()
         if not file.name.startswith(".") and file.name != "ImportCheck.zip"}
assert set(files) == {"01-Pages.pdf", "02-Scan.pdf", "03-Word.docx", "04-Windows.txt",
                      "05-Zemax.zmx", "06-CodeV.seq", "07-Transparent.png"}
for attempt in range(120):
    try:
        if ready.read_bytes() == b"ready" and all((directory / key).read_bytes() == data for key, data in files.items()):
            assert not (directory.parent / "ImportCheck.zip").exists()
            print("Independent Files provider published seven verified documents")
            break
    except FileNotFoundError:
        pass
    time.sleep(.5)
else:
    raise SystemExit("The sample publisher did not confirm all seven documents")
PYTHON
    # System Files vends these documents independently of the source app.
    xcrun simctl terminate "$phone" "$providerID" || true
    # Test against an already installed file provider, as on a real device.
    # Rebuild Files' view after it registers the new provider and its files.
    # Do not open any document or grant folder access to the test target.
    xcrun simctl shutdown "$phone"
    xcrun simctl bootstatus "$phone" -b
fi
# Keep the seeded Whisper model and the Photos writes on a dedicated device.
# The navigation suite still runs every test not explicitly assigned here.
imports=(FileImportTests DeviceSummaryTests)
media=(DownloadActionsTests MediaOperationTests PhotoWriteTests VideoGIFTests WhisperTests)
layout=(AdaptiveLayoutTests CADAndOpticsTests NavigationTests ReportTests)
# PDF conversion, folder import and table review used to share the navigation
# simulator with notes and gallery tests. That job hit the 70 minute cap after
# accessibility queries stalled. Keep those document flows on their own phone.
documents=(DocumentWorkshopTests FilteredImportTests SearchablePDFTests PDFTests TableExtractorTests)
if [[ "$suite" == media || "$suite" == all ]]; then
    whisper_sample=0
    bash scripts/seed-whisper-test.sh "$phone" "$bid" || whisper_sample=$?
    if [[ $whisper_sample -eq 77 ]]; then
        echo "::warning::Whisper model host unavailable. On-device Whisper test skipped."
        if [[ "$suite" == media ]]; then
            media=(DownloadActionsTests MediaOperationTests PhotoWriteTests VideoGIFTests)
        else
            filter_args+=(-skip-testing:NavigationTests/WhisperTests)
        fi
    elif [[ $whisper_sample -ne 0 ]]; then
        exit "$whisper_sample"
    fi
fi
# Each class belongs to exactly one suite. Unassigned tests automatically
# join navigation. A local run with no argument still executes everything.
select_suite() {
    local group=$1 test
    shift
    for test in "$@"; do
        if [[ "$suite" == "$group" ]]; then filter_args+=("-only-testing:NavigationTests/$test")
        elif [[ "$suite" == navigation ]]; then filter_args+=("-skip-testing:NavigationTests/$test"); fi
    done
}
select_suite imports "${imports[@]}"
select_suite media "${media[@]}"
select_suite layout "${layout[@]}"
select_suite documents "${documents[@]}"
if [[ "$suite" == navigation || "$suite" == all ]]; then
    # The setup test is only valid on a fresh device containing one ZIP.
    filter_args+=(-skip-testing:NavigationTests/FilesSetupTests)
fi
started=$(date '+%Y-%m-%d %H:%M:%S')
test_status=0
run_suite() {
    xcodebuild "${test_args[@]}" test-without-building ${filter_args[@]+"${filter_args[@]}"}
}
run_suite 2>&1 | tee build/ui-attempt.log || test_status=$?
# Retry one known simulator bootstrap failure, only if no test case started.
# Never retry a failed assertion or a test that timed out after launch.
if [[ $test_status -ne 0 ]] && grep -Fq 'Timed out waiting for AX loaded notification' build/ui-attempt.log &&
        ! grep -q '^Test Case ' build/ui-attempt.log; then
    echo 'Accessibility service was unavailable before any test ran. Rebooting the test simulator once.'
    xcrun simctl shutdown "$phone"
    xcrun simctl bootstatus "$phone" -b
    test_status=0
    run_suite || test_status=$?
fi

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
domains = re.compile(r"\b(NSCocoaErrorDomain|NSFileProviderErrorDomain|NSFileProviderResolverErrorDomain|"
                     r"NSPOSIXErrorDomain|NSURLErrorDomain|NSOSStatusErrorDomain)\s+Code=(-?\d{1,7})\b")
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
        codes = domains.findall(message)
        if codes:
            reason = "/".join(":".join(pair) for pair in codes[:3])
        else:
            reason = next((key for key, pattern in causes.items() if re.search(pattern, message, re.I)), "other")
        if "bookmark" in message.lower():
            reason = "bookmark/" + reason
        if reason != "other" and failures[reason] < 8:
            stamp = re.search(r"\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?", str(item.get("timestamp", "")))
            service = item.get("process")
            if service not in ("fileproviderd", "DocumentManagerService"):
                service = "Files"
            print(stamp.group() if stamp else "-", service, "event", reason)
        failures[reason] += 1
print("Import event count:", events)
print("File service errors:", dict(failures.most_common(8)))
PYTHON
exit "$test_status"
