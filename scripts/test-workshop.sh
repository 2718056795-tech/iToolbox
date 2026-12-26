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
appPath=build/workshop/Build/Products/Debug-iphonesimulator/iToolbox.app
bid=$(plutil -extract CFBundleIdentifier raw -o - "$appPath/Info.plist")
xcrun simctl install "$phone" "$appPath"
xcrun simctl privacy "$phone" grant photos-add "$bid"
result=0
xcodebuild "${args[@]}" test-without-building \
  -only-testing:DocumentTests \
  -only-testing:WorkshopUI/AdaptiveLayoutTests/testDarkModePagesAtStandardTextSize \
  -only-testing:WorkshopUI/AdaptiveLayoutTests/testDarkPDFShareButton \
  -only-testing:WorkshopUI/TableExtractorTests/testReadTableEditAndShareWord \
  -only-testing:WorkshopUI/DocumentWorkshopTests \
  -only-testing:WorkshopUI/FilteredImportTests/testConvertPDFToImagesFromFileTabAndSaveBoth \
  -resultBundlePath dist/Documents.xcresult || result=$?
xcrun xcresulttool export attachments --path dist/Documents.xcresult --output-path dist/screens
# Only this newly created test simulator receives the two synthetic pages.
python3 - "$phone" <<'PYTHON'
import json, pathlib, re, shutil, sys
root = pathlib.Path("dist/screens")
proof = root/"proof"
proof.mkdir()
for test in json.loads((root/"manifest.json").read_text()):
    for item in test["attachments"]:
        name = re.match(r"proof--([A-Za-z0-9_-]+[.][a-z]+)--", item["suggestedHumanReadableName"])
        if name:
            output = re.sub(r"_\d+_[0-9a-fA-F-]{36}(?=\.)", "", name[1])
            assert not (proof/output).exists()
            shutil.copyfile(root/item["exportedFileName"], proof/output)
dcim = pathlib.Path.home()/"Library/Developer/CoreSimulator/Devices"/sys.argv[1]/"data/Media/DCIM"
for i, photo in enumerate(sorted(p for p in dcim.glob("*/IMG_*") if p.suffix.lower() == ".png")):
    shutil.copyfile(photo, proof/("album-%d%s" % (i+1, photo.suffix.lower())))
print("Exported simulator fixtures:", sorted(p.name for p in proof.iterdir()))
PYTHON
exit "$result"
