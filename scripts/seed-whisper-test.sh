#!/bin/bash
# Only the disposable simulator's picker app receives a copy, after validation.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
if [[ $# != 2 || ! $1 =~ ^[0-9a-fA-F-]{36}$ || ! $2 =~ ^[a-zA-Z0-9.-]+\.picker$ ]]; then
    echo 'Expected a simulator UDID and the UI test app identifier.' >&2
    exit 2
fi
container=$(xcrun simctl get_app_container "$1" "$2" data)
[[ "$container" == /* && -d "$container" && ! -L "$container/Documents" ]]

# Read the app's pinned model, without executing Swift or querying "latest".
metadata=$(python3 - <<'PYTHON'
from pathlib import Path
import re
source = Path("Core/WhisperModelFile.swift").read_text()
def field(name, pattern):
    values = re.findall(r"static let " + name + r"(?:: Int64)? = " + pattern, source)
    if len(values) != 1:
        raise SystemExit("Cannot read pinned Whisper " + name)
    return values[0]
print(field("bytes", r"([0-9_]+)").replace("_", ""),
      field("sha256", r'"([0-9a-f]{64})"'),
      field("remote", r'URL\(string: "(https://huggingface\.co/ggerganov/whisper\.cpp/resolve/[0-9a-f]{40}/ggml-small-q5_1\.bin)"\)'))
PYTHON
)
read -r bytes digest remote <<< "$metadata"
name=${remote##*/}
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

# Never print a redirect URL. Exit 77 is reserved for an unreachable service,
# not a bad certificate, a missing asset, a truncated response or a local error.
result=0
http=$(curl --disable --silent --fail --location --proto '=https' --proto-redir '=https' \
    --max-redirs 5 --connect-timeout 20 --max-time 120 --max-filesize "$bytes" \
    --output "$stage/$name" --write-out '%{http_code}' "$remote") || result=$?
case "$result:$http" in
    0:200) ;;
    5:*|6:*|7:*|28:*|52:*|56:*|22:408|22:429|22:500|22:502|22:503|22:504)
        echo "Whisper sample service unreachable (curl $result, HTTP $http)." >&2
        exit 77 ;;
    *)
        echo "Whisper sample download failed (curl $result, HTTP $http)." >&2
        exit 1 ;;
esac

actual=$(shasum -a 256 < "$stage/$name")
if [[ $(wc -c < "$stage/$name") -ne "$bytes" || ${actual%% *} != "$digest" ]]; then
    echo 'Whisper sample length or SHA-256 mismatch.' >&2
    exit 1
fi
mkdir -p "$container/Documents"
mv "$stage/$name" "$container/Documents/$name"
echo "Verified $name in the simulator picker app's Documents."
