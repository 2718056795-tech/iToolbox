"""Choose the same supported SDK on Intel and Apple Silicon hosted runners."""
import argparse
import os
from pathlib import Path
import re
import subprocess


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
    choices = [apps / "Xcode_26.3.app/Contents/Developer", default]
    choices.extend(app / "Contents/Developer" for _, app in sorted(installed, reverse=True))
    for directory in dict.fromkeys(choices):
        if not directory.is_dir():
            continue
        version = probe(directory, sdk)
        if re.fullmatch(r"\d+(?:\.\d+)*", version) and int(version.split(".")[0]) >= 26:
            return directory, version
    raise SystemExit(f"No Xcode with {sdk} SDK 26 or newer. Check the hosted macOS image.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("sdk", choices=("iphoneos", "iphonesimulator"))
    args = parser.parse_args()
    active = subprocess.check_output(["xcode-select", "-p"], text=True).strip()
    path, version = select(args.sdk, Path("/Applications"), Path(active))
    print(f"Selected {path} for {args.sdk} SDK {version}")
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf-8") as env:
        print(f"DEVELOPER_DIR={path}", file=env)
