#!/bin/bash
# Compile only the required iOS slice. No model weights, hosted API or extra app extension.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    iphoneos) sdk=iphoneos; arch=arm64 ;;
    iphonesimulator) sdk=iphonesimulator; arch=$(uname -m) ;;
    *) echo 'Usage: bash scripts/build-whisper.sh iphoneos|iphonesimulator' >&2; exit 2 ;;
esac

revision=96ec4d9823e9d0211944172da35f9f29134af990
digest=4d46e659151f31535b3947e322a58b0c604d3cbe93dfb284294e989a19d25ad7
cache="$PWD/build/whisper"
archive="$cache/$revision.tar.gz"
source_dir="$cache/source"
dest="$cache/$sdk"
root="$cache/$revision-$sdk-$arch"
mkdir -p "$cache" "$dest"
if [[ ! -f "$archive" ]]; then
    curl --proto '=https' --fail --location --silent --show-error --retry 3 \
        --connect-timeout 25 --max-time 190 -o "$archive.partial" \
        "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/$revision"
    printf '%s  %s\n' "$digest" "$archive.partial" | shasum -a 256 -c -
    mv "$archive.partial" "$archive"
fi
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
if [[ ! -f "$source_dir/.itb-$revision" ]]; then
    # Extract into a fresh directory. A different revision never shares files.
    mkdir -p "$cache/src-$revision"
    tar -xzf "$archive" -C "$cache/src-$revision" --strip-components=1
    touch "$cache/src-$revision/.itb-$revision"
    ln -sfn "src-$revision" "$source_dir"
fi
command -v cmake >/dev/null || { echo 'Install CMake 3.25 or newer to build the offline speech library.' >&2; exit 1; }
cmake -S "$source_dir" -B "$root" -G Xcode \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES="$arch" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="$sdk" \
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO \
    -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
    -DWHISPER_COREML=OFF -DGGML_NATIVE=OFF -DGGML_METAL=OFF -DGGML_BLAS=OFF \
    -DGGML_ACCELERATE=ON -DGGML_OPENMP=OFF -DGGML_BACKEND_DL=OFF
cmake --build "$root" --config Release --target whisper -- -quiet
libs=()
for name in whisper ggml ggml-base ggml-cpu; do
    lib=$(find "$root" -name "lib$name.a" -type f -print | head -n 1)
    test -s "$lib" || { echo "Missing static library lib$name.a" >&2; exit 1; }
    libs+=("$lib")
done
xcrun libtool -static -o "$dest/libitb-whisper.a" "${libs[@]}"
xcrun lipo "$dest/libitb-whisper.a" -verify_arch "$arch"
echo "Whisper $revision, static $sdk $arch"
