#!/bin/bash
# Offline unless an immutable public fixture commit is explicitly supplied.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -f "$stage/check-media"; rmdir "$stage"' EXIT
swiftc -swift-version 5 -parse-as-library \
    Core/{MediaLink,MediaResolver,MediaTransfer,OriginalMedia}.swift \
    Core/{ChineseMediaParser,CommonsExtractor,MastodonExtractor,ParseVideoExtractor,PinterestExtractor,PublicPostExtractor,TweetAttachments,WebMediaParser}.swift \
    Core/{HLSPlaylist,HLSFragment,HLSDownloader,TransportStream}.swift \
    scripts/check-media.swift -o "$stage/check-media"
"$stage/check-media" "$@"
