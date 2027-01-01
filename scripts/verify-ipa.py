"""Check the packaged app rather than just the build products."""
import hashlib
import json
from pathlib import Path
import plistlib
import re
import struct
import sys
import zipfile

if not __debug__:
    raise SystemExit("Use Python without -O to run the checks.")
archive, variant = sys.argv[1:]
assert variant in ("standalone", "compatible")
standalone = variant == "standalone"
project = (Path(__file__).resolve().parents[1] / "project.yml").read_text(encoding="utf-8")
expected = dict(re.findall(r'^\s*(MARKETING_VERSION|CURRENT_PROJECT_VERSION):\s*"([0-9.]+)"\s*$', project, re.M))


def verify_binary(package, path, info):
    assert info["CFBundleShortVersionString"] == expected["MARKETING_VERSION"], path
    assert info["CFBundleVersion"] == expected["CURRENT_PROJECT_VERSION"], path
    assert info.get("DTPlatformName") == "iphoneos", "Expected a device build"
    binary = package.read(path + info["CFBundleExecutable"])
    magic, cpu, _, kind = struct.unpack_from("<IIII", binary)
    assert (magic, cpu, kind) == (0xfeedfacf, 0x0100000c, 2), f"Expected a thin arm64 executable in {path}"
    return binary


with zipfile.ZipFile(archive) as package:
    assert package.testzip() is None
    root = "Payload/iToolbox.app/"
    files = package.namelist()
    assert len(files) == len(set(files)), "Duplicate files in app archive"
    assert all(f.startswith(root) or f == "Payload/" for f in files)
    assert not any("_CodeSignature/" in f or f.endswith(".mobileprovision") for f in files)
    assert not any(f.lower().endswith((".bin", ".gguf", ".ggml", ".a", ".m4a", ".mp4")) for f in files)
    assert not any("whisper.framework" in f.lower() or "whisper.dylib" in f.lower() for f in files)
    for item in ["Whisper-LICENSE.txt", "WhisperCpp-LICENSE.txt", "ggml-LICENSE.txt",
                 "iToolbox", "PrivacyInfo.xcprivacy", "Assets.car", "NOTICE.txt", "OpticalGlass.txt",
                 "MiniWatts-LICENSE.txt", "MiniWatts-NOTICE.txt",
                 "ParseVideo-LICENSE.txt", "YTDLP-LICENSE.txt", "FileType-LICENSE.txt",
                 "Three-LICENSE.txt", "OCCT-LICENSE.txt", "OCCT-EXCEPTION.txt", "CADKit/index.html", "CADKit/viewer.js",
                 "CADKit/occt-import-js.js", "CADKit/occt-import-js.wasm"]:
        assert package.getinfo(root + item).file_size > 0, item
    assert package.read(root + "CADKit/occt-import-js.wasm")[:4] == b"\x00asm"
    canvas = package.read(root + "CADKit/index.html")
    assert b'id="model"' in canvas and b'id="annotations"' in canvas, "Incomplete 3D viewport"
    viewer = package.read(root + "CADKit/viewer.js")
    for marker in (b"raySegments", b"transparentParts", b"visibility", b"pointermove"):
        assert marker in viewer, f"Missing CAD functionality: {marker}"
    glass = package.read(root + "OpticalGlass.txt").decode("utf-8").splitlines()
    assert sum(1 for row in glass if row and not row.startswith("#")) == 1609
    assert any(row.startswith("SCHOTT\tN-BK7\t") for row in glass)
    assert any(row.startswith("CDGM\tH-K9L\t") for row in glass)
    assert not any(f.lower().endswith((".stp", ".step", ".seq", ".zmx")) for f in files)
    assert not any("/ImportSamples/" in f or f.endswith("/07-Transparent.png") for f in files)
    app = plistlib.loads(package.read(root + "Info.plist"))
    assert app["NSCameraUsageDescription"].strip()
    assert package.getinfo(root + "ZIPFoundation-LICENSE.txt").file_size > 0
    assert not app["CFBundleIdentifier"].endswith(".picker")
    # The two lens formats must remain distinct in both app targets.
    imports = app.get("UTImportedTypeDeclarations", [])
    for identifier, suffix in [("tech.itoolbox.zemax-zmx", "zmx"), ("tech.itoolbox.codev-seq", "seq")]:
        matches = [item for item in imports if item.get("UTTypeIdentifier") == identifier]
        assert len(matches) == 1, f"Missing or duplicate imported type: {identifier}"
        declaration = matches[0]
        assert set(declaration["UTTypeConformsTo"]) == {"public.data", "public.content"}, identifier
        assert declaration["UTTypeTagSpecification"]["public.filename-extension"] == [suffix], identifier
    for key in ["UIFileSharingEnabled", "LSSupportsOpeningDocumentsInPlace",
                "NSPhotoLibraryUsageDescription", "NSMicrophoneUsageDescription"]:
        assert key not in app, f"Unexpected setting or permission found in IPA: {key}"
    for key in ["NSPhotoLibraryAddUsageDescription", "NSSpeechRecognitionUsageDescription",
                "NSBluetoothAlwaysUsageDescription", "NSLocalNetworkUsageDescription"]:
        assert app.get(key, "").strip(), f"Missing permission description: {key}"
    executable = verify_binary(package, root, app)
    intents = ("MergePDFsIntent", "ImagesToPDFIntent", "ExtractPDFTextIntent")
    for intent in intents:
        assert (intent.encode() in executable) == standalone, f"Wrong Shortcuts configuration for {variant}: {intent}"
    # An executable can link the intent types even when the Xcode metadata
    # extraction step was skipped. Check the app's own Shortcuts catalog.
    catalog = root + "Metadata.appintents/extract.actionsdata"
    assert not standalone or catalog in files, "Missing Shortcuts action metadata"
    if catalog in files:
        metadata = json.loads(package.read(catalog))
        actions = metadata.get("actions", [])
        assert isinstance(actions, (dict, list)), "Invalid Shortcuts catalog"
        identifiers = {a.get("identifier") for a in actions if isinstance(a, dict)} if isinstance(actions, list) else set(actions)
        for intent in intents:
            assert (intent in identifiers) == standalone, f"Unexpected Shortcuts catalog for {variant}: {intent}"
        print("Shortcuts actions verified", len(identifiers))
    for symbol in [b"WhisperEngine", b"ggml-small-q5_1.bin", b"WhisperAssets"]:
        assert symbol in executable, f"Missing local speech support: {symbol}"
    for marker in (b"/media/fixture.png", b"example.invalid/gallery", b"ITB_PICKER", b"ITBWORDPROOF",
                   b"/originals/itb-original.png", b"/474x/itb-thumb.png",
                   b"ITBFixtureGlyph-Regular", b"LedgerFixture", b"CIDFontFixture"):
        assert marker not in executable, f"Simulator marker in IPA: {marker}"
    assert not re.search(rb"-itb-[a-z0-9-]+-fixture", executable), "Simulator test switch found in IPA"
    for marker in ("ITBPicker", "ITBReportPrivate", "ITBSpeech", "ITB-DEMO-ONLY", "USB-C 模拟充电器"):
        assert marker.encode() not in executable and not any(marker in f for f in files), "Test sample found in IPA"
    for removed in ("内部温度分布", "平均放电功率估算", "填写电池额定能量"):
        assert removed.encode() not in executable, f"Obsolete feature in IPA: {removed}"
    assert app["UIDeviceFamily"] == [1], app["UIDeviceFamily"]
    assert app["MinimumOSVersion"] == "17.0"
    assert bool(app.get("NSSupportsLiveActivities")) == standalone
    assert bool(app.get("NFCReaderUsageDescription")) == standalone
    if not standalone:
        for marker in ("NFC 标签", "当前环境无法读写 NFC"):
            assert marker.encode() not in executable, f"NFC placeholder in compatible IPA: {marker}"
    assert any(f.startswith(root + "PlugIns/") for f in files) == standalone
    if standalone:
        share = root + "PlugIns/Receive.appex/"
        receive = plistlib.loads(package.read(share + "Info.plist"))
        verify_binary(package, share, receive)
        assert receive["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".receive"
        assert receive["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.share-services"
        assert receive["SharedGroup"] == app["SharedGroup"]
        widget = root + "PlugIns/ToolboxWidget.appex/"
        info = plistlib.loads(package.read(widget + "Info.plist"))
        verify_binary(package, widget, info)
        assert info["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".widget"
        assert info["SharedGroup"] == app["SharedGroup"] == "group." + app["CFBundleIdentifier"]
        assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
    print("Verified", variant, app["CFBundleIdentifier"], app["MinimumOSVersion"], "extension:", standalone,
          "arm64", app["CFBundleShortVersionString"], app["CFBundleVersion"])
print("IPA bytes", Path(archive).stat().st_size, "SHA256", hashlib.sha256(Path(archive).read_bytes()).hexdigest())
