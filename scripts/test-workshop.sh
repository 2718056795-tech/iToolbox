#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
exec > >(tee dist/workshop.log) 2>&1
xcodebuild -version
bash scripts/build-whisper.sh iphonesimulator
bash scripts/build-cad.sh
xcodegen generate --spec document-tests.yml
runtime=$(xcrun simctl list runtimes -j | python3 -B scripts/ci_xcode.py runtime)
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
  -only-testing:WorkshopUI/TableExtractorTests/testWorkflowReviewRetainsCorrectionsUntilExplicitDiscard \
  -only-testing:WorkshopUI/DocumentWorkshopTests \
  -only-testing:WorkshopUI/FilteredImportTests/testHostedFolderFilterOpensListAndReusesOnlyFolderRequests \
  -only-testing:WorkshopUI/FilteredImportTests/testConvertPDFToImagesFromFileTabAndSaveBoth \
  -resultBundlePath dist/Documents.xcresult || result=$?
xcrun xcresulttool export attachments --path dist/Documents.xcresult --output-path dist/screens
# Only this newly created test simulator receives the two synthetic pages.
python3 - "$phone" "$result" <<'PYTHON'
import json, pathlib, re, shutil, sys
root = pathlib.Path("dist/screens")
proof = root/"proof"
proof.mkdir()
# A filtered or renamed test must not silently drop the appearance evidence.
required = {"iToolbox-Dark-" + name for name in ("Files", "Tools", "PDFTools", "Share")}
required.update("iToolbox-Table-" + name for name in ("ReviewFocused", "ReviewEdited", "ReviewRetained", "WorkflowCSV"))
required.update("iToolbox-Workshop-" + name for name in (
    "Home", "PDF", "Order", "Preview", "Saved", "SavedBatch", "Flows", "WordOptions",
    "Word", "WordBeforeSaving", "WordSource", "Codes", "Difference", "Layout", "OriginalPrint",
    "Ledger", "LedgerBeforeSaving", "LedgerSource", "LedgerOptions", "CodesListed", "CodesSelected",
    "FolderDelayed", "FolderRetryListed", "FolderRetrySelected", "FolderRetryDecoded",
    "Sheet", "Library", "LibrarySearch", "Reopened"))
for test in json.loads((root/"manifest.json").read_text()):
    for item in test["attachments"]:
        if item["exportedFileName"].lower().endswith((".png", ".jpeg", ".jpg")):
            label = item["suggestedHumanReadableName"].split("_", 1)[0]
            if (root/item["exportedFileName"]).stat().st_size:
                required.discard(label)
                if label in {"iToolbox-Workshop-" + name for name in ("LedgerSource", "LedgerBeforeSaving", "Ledger")}:
                    target = proof/(label + ".png")
                    assert not target.exists(), "Ambiguous Word preview screenshot"
                    shutil.copyfile(root/item["exportedFileName"], target)
        name = re.match(r"proof--([A-Za-z0-9_-]+[.][a-z]+)--", item["suggestedHumanReadableName"])
        if name:
            output = re.sub(r"_\d+_[0-9a-fA-F-]{36}(?=\.)", "", name[1])
            assert not (proof/output).exists()
            shutil.copyfile(root/item["exportedFileName"], proof/output)
dcim = pathlib.Path.home()/"Library/Developer/CoreSimulator/Devices"/sys.argv[1]/"data/Media/DCIM"
for i, photo in enumerate(sorted(p for p in dcim.glob("*/IMG_*") if p.suffix.lower() == ".png")):
    shutil.copyfile(photo, proof/("album-%d%s" % (i+1, photo.suffix.lower())))
print("Exported simulator fixtures:", sorted(p.name for p in proof.iterdir()))
if sys.argv[2] == "0" and required:
    raise SystemExit("Missing simulator screenshots: " + ", ".join(sorted(required)))
PYTHON
exit "$result"
