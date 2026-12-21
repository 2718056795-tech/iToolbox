"""Check the packaged app rather than just the build products."""
import plistlib
import sys
import zipfile

archive, variant = sys.argv[1:]
standalone = variant == "standalone"
with zipfile.ZipFile(archive) as package:
    assert package.testzip() is None
    root = "Payload/iToolbox.app/"
    files = package.namelist()
    assert all(f.startswith(root) or f == "Payload/" for f in files)
    assert not any("_CodeSignature/" in f or f.endswith(".mobileprovision") for f in files)
    for item in ["iToolbox", "PrivacyInfo.xcprivacy", "Assets.car", "NOTICE.txt",
                 "MiniWatts-LICENSE.txt", "MiniWatts-NOTICE.txt", "Cloudflare-LICENSE.txt",
                 "SystemInfoKit-LICENSE.txt"]:
        assert package.getinfo(root + item).file_size > 0, item
    app = plistlib.loads(package.read(root + "Info.plist"))
    assert app["UIDeviceFamily"] == [1], app["UIDeviceFamily"]
    assert app["MinimumOSVersion"] == "17.0"
    assert bool(app.get("NSSupportsLiveActivities")) == standalone
    assert bool(app.get("NFCReaderUsageDescription")) == standalone
    assert any(f.startswith(root + "PlugIns/") for f in files) == standalone
    if standalone:
        widget = root + "PlugIns/ToolboxWidget.appex/"
        info = plistlib.loads(package.read(widget + "Info.plist"))
        assert package.getinfo(widget + info["CFBundleExecutable"]).file_size > 0
        assert info["CFBundleIdentifier"] == app["CFBundleIdentifier"] + ".widget"
        assert info["SharedGroup"] == app["SharedGroup"] == "group." + app["CFBundleIdentifier"]
        assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
    print("Verified", variant, app["CFBundleIdentifier"], app["MinimumOSVersion"], "extension:", standalone)
