#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
    echo '需要 macOS 和 Apple Network.framework 才能运行无线 U 盘回环测试。' >&2
    exit 2
fi
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macosx13.0" -D ITB_DRIVE_TEST \
    Core/DriveProtocol.swift Core/DriveFile.swift Core/ImportItem.swift \
    Core/ImportFormat.swift Core/OpenedImport.swift Core/FilteredFolder.swift \
    App/Drive/DrivePortal.swift App/Drive/DriveServer.swift scripts/drive-test.swift \
    -framework Network -o "$stage/drive-test"
# Keep all transient files in this run's private directory. Never log networking diagnostics.
TMPDIR="$stage" OS_ACTIVITY_MODE=disable "$stage/drive-test" 2>/dev/null
