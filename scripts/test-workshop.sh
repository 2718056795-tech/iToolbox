#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
for previous in dist/workshop.log dist/Documents.xcresult dist/screens; do
    if [[ -e "$previous" || -L "$previous" ]]; then
        echo "Previous workshop output at $previous. Use a fresh output directory." >&2
        exit 1
    fi
done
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
# Collect evidence even on XCTest failure. Never replace its exit status.
evidence=0
xcrun xcresulttool export attachments --path dist/Documents.xcresult --output-path dist/screens || evidence=$?
if (( evidence == 0 )); then
    # Only this newly created test simulator receives the two synthetic pages.
    python3 -B - "$phone" <<'PYTHON' || evidence=$?
import json, pathlib, re, shutil, sys
from zipfile import ZipFile

if not __debug__:
    raise SystemExit("Use Python without -O to run the checks.")
root = pathlib.Path("dist/screens")
proof = root/"proof"
proof.mkdir()
errors = []

def copy_fixture(source, target):
    if target.exists():
        errors.append("Duplicate fixture: " + target.name)
        return
    shutil.copyfile(source, target)

# A filtered or renamed test must not silently drop the appearance evidence.
required = {"iToolbox-Dark-" + name for name in ("Files", "Tools", "PDFTools", "Share")}
required.update("iToolbox-Table-" + name for name in ("ReviewFocused", "ReviewEdited", "ReviewRetained", "WorkflowCSV"))
required.update("iToolbox-FilteredFiles-" + name for name in (
    "HostedFolder", "PDFToImages-Selected", "PDFToImages", "LongImage", "JPEG", "JPEG-Name", "JPEG-Saved"))
required.update("iToolbox-Workshop-" + name for name in (
    "Home", "PDF", "Order", "Preview", "Saved", "SavedBatch", "Flows", "WordOptions",
    "Word", "WordBeforeSaving", "WordSource", "Codes", "Difference", "Layout", "OriginalPrint",
    "Ledger", "LedgerBeforeSaving", "LedgerSource", "LedgerOptions", "CodesListed", "CodesSelected",
    "FolderDelayed", "FolderRetryListed", "FolderRetrySelected", "FolderRetryDecoded",
    "CameraEntry", "CameraUnavailable", "UnsavedPDF", "ContinueCompression", "CompressionResult", "ReturnedPDF",
    "CodesExcel", "Slides", "SlidesPreview",
    "Sheet", "Library", "LibrarySearch", "Reopened"))
previews = {"iToolbox-Workshop-" + name for name in ("LedgerSource", "LedgerBeforeSaving", "Ledger")}
for test in json.loads((root/"manifest.json").read_text()):
    for item in test["attachments"]:
        source = root/item["exportedFileName"]
        title = item["suggestedHumanReadableName"]
        label = title.split("_", 1)[0]
        image = source.suffix.lower() in (".png", ".jpeg", ".jpg")
        if not image and not title.startswith("proof--"):
            continue
        if source.parent != root or source.is_symlink() or not source.is_file() or not source.stat().st_size:
            errors.append("Missing, empty or invalid attachment: " + title)
            continue
        if image:
            required.discard(label)
            if label in previews:
                copy_fixture(source, proof/(label + ".png"))
        name = re.match(r"proof--([A-Za-z0-9_-]+[.][a-z]+)--", title)
        if name:
            output = re.sub(r"_\d+_[0-9a-fA-F-]{36}(?=\.)", "", name[1])
            copy_fixture(source, proof/output)
        elif title.startswith("proof--"):
            errors.append("Invalid fixture name: " + title)
dcim = pathlib.Path.home()/"Library/Developer/CoreSimulator/Devices"/sys.argv[1]/"data/Media/DCIM"
photos = sorted(p for p in dcim.glob("*/IMG_*") if p.suffix.lower() == ".png")
for i, photo in enumerate(photos, 1):
    copy_fixture(photo, proof/f"album-{i}.png")
print("Exported simulator fixtures:", sorted(p.name for p in proof.iterdir()))
if required:
    errors.append("Missing simulator screenshots: " + ", ".join(sorted(required)))
if len(photos) != 2 or any(not (proof/f"album-{i}.png").stat().st_size for i in (1, 2)):
    errors.append("Expected two nonempty simulator album PNGs")

# Check the exported copies here even when the independent job cannot start.
# The full independent checks (including OCR) are still required.
try:
    with ZipFile(proof/"photos.zip") as archive:
        assert archive.namelist() == ["ALPHA.png", "BRAVO.png"], "Unexpected ZIP members or order"
        assert archive.testzip() is None, "Bad ZIP CRC"
        for i, member in enumerate(archive.namelist(), 1):
            assert archive.read(member) == (proof/f"copy-{i}.png").read_bytes(), "Mismatch: " + member
    print("Verified exported photos.zip and both renamed copies")
except Exception as error:
    errors.append("ZIP readback failed: " + str(error))
if errors:
    raise SystemExit("\n".join(errors))
PYTHON
fi
echo "Workshop exit codes: XCTest=$result evidence=$evidence"
if (( result != 0 )); then exit "$result"; fi
exit "$evidence"
