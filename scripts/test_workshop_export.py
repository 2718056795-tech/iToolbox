"""Exercise only the workshop export block with in-memory fixtures and stubbed commands."""
from contextlib import redirect_stdout
from io import BytesIO, StringIO
import json
from pathlib import Path
import subprocess
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from zipfile import ZipFile


script = Path(__file__).with_name("test-workshop.sh").read_text()
tail = script[script.index("evidence=0\n"):]
export = tail.split("<<'PYTHON'", 1)[1].split("\n", 1)[1].split("\nPYTHON\n", 1)[0]
root = Path("dist/screens")
proof = root/"proof"
cards = (("ALPHA.png", b"first"), ("BRAVO.png", b"second"))


def archive(entries=cards):
    stream = BytesIO()
    with ZipFile(stream, "w") as bundle:
        for name, data in entries:
            bundle.writestr(name, data)
    return stream.getvalue()


class WorkshopExportTests(unittest.TestCase):
    def setUp(self):
        self.files = {}
        self.attachments = []
        self.photos = [Path("IMG_1.png"), Path("IMG_2.png")]
        labels = {
            "Dark": "Files Tools PDFTools Share",
            "Table": "ReviewFocused ReviewEdited ReviewRetained WorkflowCSV",
            "FilteredFiles": "HostedFolder PDFToImages-Selected PDFToImages LongImage JPEG JPEG-Name JPEG-Saved",
            "Workshop": ("Home PDF Order Preview Saved SavedBatch Flows WordOptions Word WordBeforeSaving "
                         "WordSource Codes Difference Layout OriginalPrint Ledger LedgerBeforeSaving LedgerSource "
                         "LedgerOptions CodesListed CodesSelected FolderDelayed FolderRetryListed FolderRetrySelected "
                         "FolderRetryDecoded Sheet Library LibrarySearch Reopened CameraEntry CameraUnavailable "
                         "UnsavedPDF ContinueCompression CompressionResult ReturnedPDF CodesExcel Slides SlidesPreview"),
        }
        for group, names in labels.items():
            for name in names.split():
                self.attach(f"iToolbox-{group}-{name}_1", name + ".png", b"shot")
        self.attach("proof--photos.zip--", "a.data", archive())
        self.attach("proof--copy-1_1_12345678-1234-1234-1234-123456789abc.png--", "b.data", b"first")
        self.attach("proof--copy-2.png--", "c.data", b"second")
        for photo in self.photos:
            self.files[photo] = b"photo"

    def attach(self, title, filename, contents):
        self.attachments.append({"suggestedHumanReadableName": title, "exportedFileName": filename})
        self.files[root/filename] = contents

    def check_export(self, *expected_errors):
        files = self.files.copy()
        manifest = json.dumps([{"attachments": self.attachments}])

        def read(path):
            if path not in files:
                raise FileNotFoundError(str(path))
            return files[path]

        output = StringIO()
        with patch.multiple(Path, home=lambda: Path("home"), mkdir=lambda p: None,
                            read_text=lambda p: manifest, read_bytes=read,
                            is_symlink=lambda p: False, is_file=lambda p: p in files, exists=lambda p: p in files,
                            stat=lambda p: SimpleNamespace(st_size=len(read(p))),
                            glob=lambda p, pattern: self.photos, iterdir=lambda p: [f for f in files if f.parent == p]), \
                patch("shutil.copyfile", lambda src, dst: files.__setitem__(dst, read(src))), \
                patch("zipfile.ZipFile", lambda path: ZipFile(BytesIO(read(path)))), \
                patch.object(sys, "argv", ["-", "synthetic"]), redirect_stdout(output):
            if expected_errors:
                with self.assertRaises(SystemExit) as failure:
                    exec(export, {})
                for message in expected_errors:
                    self.assertIn(message, str(failure.exception))
            else:
                exec(export, {})
        return files, output.getvalue()

    def test_complete_and_missing_screens(self):
        files, log = self.check_export()
        self.assertIn("Verified exported photos.zip", log)
        self.assertEqual(files[proof/"copy-1.png"], b"first")
        self.assertEqual(files[proof/"iToolbox-Workshop-Ledger.png"], b"shot")
        for item in self.attachments[:53]:
            path = root/item["exportedFileName"]
            with self.subTest(path=path):
                data = self.files.pop(path)
                self.check_export("Missing simulator screenshots: " + item["suggestedHumanReadableName"].split("_")[0])
                self.files[path] = data

    def test_partial_export_preserves_other_evidence(self):
        self.files[root/"CameraEntry.png"] = b""
        self.attachments = [a for a in self.attachments if a["exportedFileName"] != "SlidesPreview.png"]
        self.photos.pop()
        del self.files[root/"b.data"]
        files, _ = self.check_export("Missing simulator screenshots: iToolbox-Workshop-CameraEntry, "
                                     "iToolbox-Workshop-SlidesPreview", "album PNGs", "ZIP readback failed")
        self.assertEqual(files[proof/"copy-2.png"], b"second")

    def test_missing_corrupt_reordered_and_mismatched_zip(self):
        for filename in ("a.data", "b.data", "c.data"):
            data = self.files.pop(root/filename)
            self.check_export("ZIP readback failed")
            self.files[root/filename] = data
        for data in [b"broken", archive(cards[::-1]), archive(cards + (("EXTRA.png", b"x"),)),
                     archive((("OTHER.png", b"first"), cards[1])), archive().replace(b"first", b"FIRST")]:
            self.files[root/"a.data"] = data
            self.check_export("ZIP readback failed")
        self.files[root/"a.data"] = archive()
        self.files[root/"c.data"] = b"other"
        self.check_export("Mismatch: BRAVO.png")

    def test_reject_duplicate_without_overwriting_original(self):
        self.attach("proof--copy-1.png--", "d.data", b"different")
        self.attach("iToolbox-Workshop-Ledger_2", "other.png", b"different")
        files, _ = self.check_export("Duplicate fixture: copy-1.png", "Duplicate fixture: iToolbox-Workshop-Ledger.png")
        self.assertEqual(files[proof/"copy-1.png"], b"first")
        self.assertEqual(files[proof/"iToolbox-Workshop-Ledger.png"], b"shot")

    def test_nonlocal_attachment_and_empty_or_extra_album_images_fail(self):
        self.attach("proof--other.txt--", "../other.data", b"outside")
        self.files[self.photos[0]] = b""
        self.check_export("invalid attachment: proof--other.txt--", "album PNGs")
        self.files[self.photos[0]] = b"photo"
        self.photos.append(Path("IMG_3.png"))
        self.files[self.photos[-1]] = b"extra"
        self.check_export("album PNGs")

    def test_previous_output_stops_before_tee_or_build(self):
        guard = script[script.index("for previous in "):script.index("exec >")]
        paths = ("dist/workshop.log", "dist/Documents.xcresult", "dist/screens")
        for existing in (None, *paths):
            check = guard
            for path in paths:
                check = check.replace(path, "." if existing == path else "/dev/null/absent")
            run = subprocess.run(["/bin/bash", "-c", check], env={"PATH": ""}, capture_output=True, text=True)
            self.assertEqual(run.returncode, int(existing is not None), run.stderr)

    def test_xctest_exit_takes_priority_even_if_export_or_validation_fails(self):
        self.assertNotIn("xcodebuild", tail)
        self.assertNotIn("simctl", tail)
        for result in (0, 65):
            for extraction, validation in ((0, 0), (0, 1), (7, 0)):
                stubs = (f"set -euo pipefail\nphone=fake\nresult={result}\n"
                         f"xcrun() {{ return {extraction}; }}\n"
                         f"python3() {{ echo checked; return {validation}; }}\n")
                run = subprocess.run(["/bin/bash", "-c", stubs + tail], env={"PATH": ""},
                                     capture_output=True, text=True)
                self.assertEqual(run.returncode, result or extraction or validation, run.stderr)
                self.assertEqual("checked" in run.stdout, extraction == 0)
                self.assertIn(f"XCTest={result} evidence={extraction or validation}", run.stdout)


if __name__ == "__main__":
    unittest.main()
