"""Choose the same supported SDK on Intel and Apple Silicon hosted runners."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


def sdk_version(directory, sdk):
    result = subprocess.run(
        ["xcrun", "--sdk", sdk, "--show-sdk-version"],
        env={**os.environ, "DEVELOPER_DIR": str(directory)},
        capture_output=True, text=True,
    )
    return result.stdout.strip() if result.returncode == 0 else ""


def select(sdk, apps, default, probe=sdk_version):
    # Some hosted images still default to Xcode 16.4, which cannot compile
    # SpeechTranscriber or Liquid Glass. Check the requested SDK on both CPUs.
    installed = []
    for app in apps.glob("Xcode_*.app"):
        match = re.fullmatch(r"Xcode_(\d+(?:\.\d+){0,2})\.app", app.name)
        if match and int(match[1].split(".")[0]) >= 26:
            installed.append((tuple(map(int, match[1].split("."))), app))
    choices = [apps / "Xcode_26.3.app/Contents/Developer", default, apps / "Xcode.app/Contents/Developer"]
    choices.extend(app / "Contents/Developer" for _, app in sorted(installed, reverse=True))
    for directory in dict.fromkeys(choices):
        if directory is None or not directory.is_dir():
            continue
        version = probe(directory, sdk)
        if re.fullmatch(r"\d+(?:\.\d+)*", version) and int(version.split(".")[0]) >= 26:
            return directory, version
    raise SystemExit(f"No Xcode with {sdk} SDK 26 or newer. Check the hosted macOS image.")


def simulator_runtime(runtimes, sdk):
    # Use the same compatible OS for the workshop and navigation suites.
    # A newer runtime can be installed next to an older Xcode on the host.
    if not re.fullmatch(r"\d+(?:\.\d+)*", sdk):
        raise SystemExit("Cannot determine iOS Simulator SDK")
    supported = int(sdk.split(".")[0])
    choices = []
    for item in runtimes:
        identifier = item.get("identifier", "")
        version = item.get("version", "")
        if (item.get("isAvailable") and re.fullmatch(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-\d+(?:-\d+)*", identifier)
                and re.fullmatch(r"\d+(?:\.\d+)*", version)):
            key = tuple(map(int, version.split(".")))
            if 26 <= key[0] <= supported:
                choices.append((key, identifier))
    if not choices:
        raise SystemExit(f"No available iOS 26+ runtime for SDK {sdk}")
    return max(choices)[1]


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("sdk", choices=("iphoneos", "iphonesimulator", "runtime"))
    args = parser.parse_args()
    if args.sdk == "runtime":
        sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True)
        print(simulator_runtime(json.load(sys.stdin)["runtimes"], sdk.strip()))
        sys.exit(0)
    selected = subprocess.run(["xcode-select", "-p"], text=True, capture_output=True)
    active = selected.stdout.strip() if selected.returncode == 0 else ""
    path, version = select(args.sdk, Path("/Applications"), Path(active) if active else None)
    print(f"Selected {path} for {args.sdk} SDK {version}")
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
        print(f"DEVELOPER_DIR={path}", file=env)
