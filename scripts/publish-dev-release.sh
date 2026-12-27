#!/bin/bash
# Publish unsigned dev IPAs as GitHub pre-releases.
# Only a push to dev may call this. Pull requests stay read-only.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${GITHUB_EVENT_NAME:-}" != push || "${GITHUB_REF:-}" != refs/heads/dev ]]; then
    echo "Skip release publish outside a push to dev."
    exit 0
fi

compatible=${1:-dist/iToolbox-compatible.ipa}
standalone=${2:-dist/iToolbox-standalone.ipa}
test -s "$compatible"
test -s "$standalone"
python3 scripts/verify-ipa.py "$compatible" compatible
python3 scripts/verify-ipa.py "$standalone" standalone

build=$(python3 - "$compatible" <<'PY'
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as package:
    info = plistlib.loads(package.read("Payload/iToolbox.app/Info.plist"))
print(info["CFBundleVersion"])
PY
)
short=$(git rev-parse --short=7 HEAD)
archive="dev-b${build}-${short}"
sums=dist/SHA256SUMS.txt
sha256sum "$compatible" "$standalone" | sed 's#dist/##' > "$sums"

notes=$(cat <<EOF
Unsigned iToolbox dev build ${build} from ${GITHUB_SHA}.
LiveContainer / SideStore / AltStore can import the IPA URL directly. No GitHub login.

Latest compatible: https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-compatible.ipa
Latest standalone: https://github.com/2718056795-tech/iToolbox/releases/download/dev-latest/iToolbox-standalone.ipa
This build: https://github.com/2718056795-tech/iToolbox/releases/tag/${archive}
EOF
)

publish() {
    local tag=$1
    shift
    if gh release view "$tag" >/dev/null 2>&1; then
        gh release upload "$tag" "$@" --clobber
        gh release edit "$tag" --prerelease --title "$tag" --notes "$notes"
    else
        gh release create "$tag" "$@" --prerelease --target "$GITHUB_SHA" --title "$tag" --notes "$notes"
    fi
}

# Rolling tag keeps one stable download URL. Assets are replaced in place.
# The tag itself is not force-moved, so branch history stays untouched.
if [[ "$(gh api "repos/$GITHUB_REPOSITORY/branches/dev" --jq '.commit.sha')" != "$GITHUB_SHA" ]]; then
    echo "A newer commit reached dev. Skipping publication."
    exit 0
fi
publish dev-latest "$compatible" "$standalone" "$sums"
# Each verified build keeps its own pre-release for later review.
if gh release view "$archive" >/dev/null 2>&1; then
    echo "Archive release $archive already exists."
else
    gh release create "$archive" "$compatible" "$standalone" "$sums" \
        --prerelease --target "$GITHUB_SHA" --title "$archive" --notes "$notes"
fi
