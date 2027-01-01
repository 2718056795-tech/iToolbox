"""Exercise the toolchain choice without needing Xcode on the test host."""
from pathlib import Path
import tempfile
import unittest

from ci_xcode import select, simulator_runtime


class SDKSelectionTests(unittest.TestCase):
    def setUp(self):
        root = tempfile.TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.apps = Path(root.name)
        self.versions = {}
        self.default = self.install("16.4", "18.5")

    def install(self, name, version):
        directory = self.apps / f"Xcode_{name}.app/Contents/Developer"
        directory.mkdir(parents=True)
        self.versions[directory] = version
        return directory

    def choose(self, sdk="iphonesimulator"):
        return select(sdk, self.apps, self.default, lambda path, _: self.versions[path])[0]

    def test_pin_over_old_default_on_either_architecture(self):
        preferred = self.install("26.3", "26.2")
        for sdk in ("iphoneos", "iphonesimulator"):
            self.assertEqual(self.choose(sdk), preferred)

    def test_supported_system_default_on_new_host(self):
        self.default = self.install("26.5", "26.5")
        self.assertEqual(self.choose(), self.default)

    def test_missing_selection_does_not_hide_unversioned_xcode(self):
        self.default = None
        directory = self.apps / "Xcode.app/Contents/Developer"
        directory.mkdir(parents=True)
        self.versions[directory] = "26.4"
        self.assertEqual(self.choose(), directory)

    def test_runtime_must_be_available_and_supported_by_the_selected_xcode(self):
        def runtime(version, platform="iOS", available=True):
            return dict(identifier="com.apple.CoreSimulator.SimRuntime." + platform + "-" + version.replace(".", "-"),
                        version=version, isAvailable=available)
        raw = [runtime("18.5"), runtime("26.2", available=False), runtime("26.3", "watchOS"),
               runtime("27.0"), runtime("26.beta"), {}]
        with self.assertRaisesRegex(SystemExit, "No available"):
            simulator_runtime(raw, "26.2")
        self.assertEqual(simulator_runtime(raw, "27.0"), runtime("27.0")["identifier"])
        raw.extend([runtime("26.9"), runtime("26.10")])
        self.assertEqual(simulator_runtime(raw, "26.2"), runtime("26.10")["identifier"])
        with self.assertRaisesRegex(SystemExit, "Cannot determine"):
            simulator_runtime(raw, "")

    def test_unusable_pin_falls_back_to_newest_stable_sdk(self):
        self.install("26.3", "")
        self.install("26.9", "26.9")
        latest = self.install("26.10", "26.10")
        self.install("27_beta", "27.0")
        self.assertEqual(self.choose(), latest)

    def test_device_sdk_is_not_enough_for_simulator(self):
        self.install("26.3", "26.2")
        with self.assertRaisesRegex(SystemExit, "iphonesimulator SDK 26"):
            select("iphonesimulator", self.apps, self.default,
                   lambda path, sdk: self.versions[path] if sdk == "iphoneos" else "")

    def test_unsupported_or_malformed_sdk_fails_before_build(self):
        self.install("26.3", "26test")
        with self.assertRaisesRegex(SystemExit, "iphoneos SDK 26"):
            self.choose("iphoneos")


if __name__ == "__main__":
    unittest.main()
