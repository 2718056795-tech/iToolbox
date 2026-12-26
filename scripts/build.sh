#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-compatible}" in
    compatible) variant=compatible; spec=project.yml ;;
    standalone) variant=standalone; spec=standalone.yml ;;
    *) echo 'Usage: scripts/build.sh [compatible|standalone]' >&2; exit 2 ;;
esac
mkdir -p dist
exec > >(tee "dist/$variant.log") 2>&1
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcodegen --version
bash scripts/build-whisper.sh iphoneos
bash scripts/build-cad.sh
if [[ "$variant" == compatible ]]; then bash scripts/test-cad.sh; fi
xcodegen generate --spec "$spec"
root="$PWD/build/$variant"
xcodebuild -project iToolbox.xcodeproj -scheme iToolbox -configuration Release \
    -destination generic/platform=iOS -derivedDataPath "$root" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
app="$root/Build/Products/Release-iphoneos/iToolbox.app"
test -x "$app/iToolbox"
plutil -lint "$app/Info.plist"
if [[ "$variant" = standalone ]]; then
    test -x "$app/PlugIns/ToolboxWidget.appex/ToolboxWidget"
else
    test ! -d "$app/PlugIns"
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$app" "$stage/Payload/iToolbox.app"
(cd "$stage" && /usr/bin/zip -qry package.ipa Payload)
mv "$stage/package.ipa" "dist/iToolbox-$variant.ipa"
shasum -a 256 "dist/iToolbox-$variant.ipa"
python3 scripts/verify-ipa.py "dist/iToolbox-$variant.ipa" "$variant"
