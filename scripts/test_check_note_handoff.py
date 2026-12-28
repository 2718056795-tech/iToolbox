"""Synthetic navigation.log regressions. Run with python3 -B scripts/test_check_note_handoff.py."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import runpy
import unittest


audit = runpy.run_path(str(Path(__file__).with_name("check-note-handoff.py")))
PDF = "PDFThroughFiles"
NOTES = "NotesFromTextThroughFiles"
CANCEL = "NotesFromTextThroughFilesAfterCancellingOpen"
RESULT = "Synthetic Files result: selections=1 extraConfirmations=0"


def shot(stage, filename="01-Pages"):
    return f"    t = 10.00s Added attachment named 'iToolbox-Files-PDF-{filename}-{stage}'"


def case(name, body, status="passed"):
    test = f"Test Case '-[NavigationTests.FileImportTests test{name}]'"
    return f"{test} started.\n{body}\n{test} {status} (20.000 seconds).\n"


class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.bodies = {}
        for name, filename in audit["DIRECT"].items():
            actions = []
            if name.endswith("AfterCancellingOpen"):
                actions.extend([shot("BeforeCancel"), "Synthetic Files reopen: reason=cancel"])
            actions += [shot("Picker"), f"Synthetic Files selection {filename}, visible frame (0, 0)"]
            if name not in ("ZemaxThroughFiles", "CodeVThroughHostedFiles"):
                actions += ["Files grid tap (10, 5)"]
                if not name.startswith("Notes") or name.endswith("AfterCancellingOpen"):
                    actions += [shot("Selected")]
            actions += [RESULT, shot("Imported", filename)]
            self.bodies[name] = "\n".join(actions)
        self.bodies.update(dict.fromkeys(audit["OTHERS"], ""))

    def log(self):
        return "".join(case(name, body) for name, body in self.bodies.items())

    def report(self, log, expected=False, version="53"):
        output = StringIO()
        with redirect_stdout(output):
            passed = audit["check"](log, version)
        self.assertEqual(passed, expected, output.getvalue())
        return output.getvalue()

    def test_complete_serial_run_without_optional_system_diagnostics(self):
        lines = self.log().splitlines()
        log = "other\tITB_PICKER note-error\n" + "\n".join("imports\tstep\t" + s for s in lines)
        report = self.report(log, True)
        self.assertIn("Direct first selection 12/12, recovered 0, folder or paste 3/3", report)
        self.assertEqual(report.count(" FIRST\n"), 12)

    def test_58_requires_a_single_selection_and_actual_word_preview_after_import(self):
        self.report(self.log(), False, "58")
        key = audit["WORD_IMPORT"]
        proof = shot("WordPreview").replace("Files-PDF-", "Files-Word-")
        self.bodies[key] = self.bodies[PDF].replace("Files-PDF-", "Files-Word-") + "\n" + proof
        complete = self.log()
        self.assertIn("Direct first selection 13/13", self.report(complete, True, "58"))
        self.assertIn("Direct first selection 13/13", self.report(complete, True, "59"))
        self.report(complete.replace(proof, ""), False, "59")
        self.report(complete.replace(proof, ""), False, "58")
        self.report(complete.replace(proof, proof + "\n" + proof), False, "58")
        self.report(complete.replace(proof, 'Files grid tap (10, 5)\n' + proof), False, "58")
        self.report(complete.replace(proof, 'Tap "document-files" Button\n' * 2 + proof), False, "58")
        self.bodies[key] = proof + "\n" + self.bodies[key].replace(proof, "")
        self.report(self.log(), False, "58")

    def test_cold_reopen_before_counters_is_not_first(self):
        for evidence in (shot("ColdStart"), shot("Reopened"), shot("Retry"),
                         "Synthetic Files reopen: reason=cold", "Synthetic Files reopen: reason=retry"):
            with self.subTest(evidence=evidence):
                report = self.report(self.log().replace(shot("Picker"), evidence + "\n" + shot("Picker"), 1))
                self.assertIn("11/12, recovered 1", report)

    def test_only_explicit_cancel_before_selection_is_allowed(self):
        cancel = "Synthetic Files reopen: reason=cancel\n"
        self.report(self.log(), True)
        self.report(self.log().replace(cancel, "", 1))
        self.report(self.log().replace(cancel, cancel * 2))
        self.report(self.log().replace(shot("BeforeCancel"), "", 1))
        self.bodies[CANCEL] = self.bodies[CANCEL].replace(cancel, "") + "\n" + cancel
        self.report(self.log())
        self.bodies[CANCEL] = self.bodies[CANCEL].replace(cancel, "")
        self.bodies[NOTES] = cancel + self.bodies[NOTES]
        self.assertIn(NOTES + " RETRY reopen", self.report(self.log()))

    def test_single_file_then_user_initiated_copy_in_that_order(self):
        def trace(*events):
            return "\n".join("ITB_PICKER " + event for event in events)
        single = trace("present-open", "single-one", "presented")
        alternate = trace("present-copy", "confirm-one", "presented")
        accepted = trace("picked", "receive", "note-ready")
        self.bodies[NOTES] += "\n" + single + "\n" + accepted
        self.bodies[CANCEL] += "\n" + "\n".join([single, trace("cancel"), alternate, accepted])
        log = self.log()
        self.report(log, True)
        self.report(log.replace(single, trace("present-copy", "single-one"), 1))
        self.report(log.replace(alternate, single))
        self.report(log.replace(trace("cancel") + "\n", "") + "\n")
        self.report(log.replace(trace("cancel") + "\n", "").replace(alternate + "\n" + accepted,
                     alternate + "\n" + accepted + "\n" + trace("cancel")))

    def test_57_copy_first_and_only_one_scoped_read_after_an_explicit_cancel(self):
        single = "ITB_PICKER present-copy\nITB_PICKER single-one\n"
        reopen = "ITB_PICKER cancel\nITB_PICKER present-open\nITB_PICKER confirm-one\n"
        done = "ITB_PICKER picked\nITB_PICKER receive\nITB_PICKER note-ready"
        self.bodies[NOTES] += "\n" + single + done
        self.bodies[CANCEL] += "\n" + single + reopen + done
        log = self.log()
        self.report(log, True, "57")
        self.report(log, False, "53")
        for change in [log.replace("present-copy", "present-open", 1),
                       log.replace("present-open", "present-copy"),
                       log.replace(single, single + reopen, 1),
                       log.replace("ITB_PICKER cancel\n", ""),
                       log.replace("single-one", "confirm-one", 1)]:
            self.report(change, False, "57")

    def test_57_note_requires_single_tap_even_without_a_retry_counter(self):
        original = self.bodies[NOTES]
        self.bodies[PDF] = self.bodies[PDF].replace(RESULT, 'Tap "Open" Button\n' + RESULT)
        self.bodies[CANCEL] = self.bodies[CANCEL].replace(RESULT, 'Tap "打开" Button\n' + RESULT)
        self.report(self.log(), True, "57")
        for event in (shot("Selected"), 'Tap "打开" Button', 'Tap "Open (1)" Button'):
            with self.subTest(event=event):
                self.bodies[NOTES] = original.replace(RESULT, event + "\n" + RESULT)
                self.assertIn(NOTES + " RETRY extra-confirmation", self.report(self.log(), False, "57"))
                self.report(self.log(), True, "53")

    def test_repeat_selection_and_extra_open_count_even_when_recovered(self):
        self.bodies[NOTES] = self.bodies[NOTES].replace("extraConfirmations=0", "extraConfirmations=1")
        self.bodies[PDF] = self.bodies[PDF].replace("selections=1", "selections=2")
        report = self.report(self.log())
        self.assertIn("10/12, recovered 2", report)
        self.assertIn("RETRY reselection", report)
        self.assertIn("RETRY extra-confirmation", report)

    def test_visible_repeat_actions_override_clean_final_counters(self):
        for action, reason in [('Tap "notes-import" Button\n' * 2, "reopen"),
                               ('Tap "打开" Button\nTap "Open (1)" Button\n', "extra-confirmation"),
                               ('Files list tap (14, 15)\n', "reselection")]:
            with self.subTest(action=action):
                log = self.log().replace(RESULT, action + RESULT, 1)
                self.assertIn("RETRY " + reason, self.report(log))

    def test_failed_retry_without_result_counts_as_failure(self):
        body = self.bodies[NOTES]
        failed = body.split(RESULT)[0] + "Synthetic Files reopen: reason=retry\nFiles list tap (3, 4)\n" + shot("Failure")
        report = self.report(self.log().replace(case(NOTES, body), case(NOTES, failed, "failed")))
        self.assertIn("CHECK failed reopen reselection", report)
        self.assertIn("11/12, recovered 0", report)
        self.assertIn("failed or inconclusive 1", report)

    def test_diagnostic_events_are_scoped_across_midnight(self):
        self.bodies[NOTES] = "t = 0.00s Start Test at 2026-12-27 23:59:52.500\n" + self.bodies[NOTES]
        log = self.log() + "23:59:52.490 ITB_PICKER cancel\n23:59:54 ITB_PICKER present-copy\n"
        delivered = "00:00:01.300 ITB_PICKER picked\n00:00:01.400 ITB_PICKER receive\n"
        self.report(log + delivered + "00:00:12.500 ITB_PICKER note-error\n", True)
        self.assertIn("CHECK passed callback", self.report(log))
        for event in ("stale-picked", "stale-delivery", "note-error", "host-dismantled",
                      "present-folder", "picked", "receive", "cancel", "present-open"):
            with self.subTest(event=event):
                self.report(log + delivered + f"00:00:02 ITB_PICKER {event}\n")

    def test_no_false_positive_on_invalid_or_truncated_evidence(self):
        for bad in ("", RESULT + "\n" + RESULT, RESULT.replace("=1", "=0"),
                    RESULT.replace("=1", "=01"), RESULT.replace("=0", "=x")):
            with self.subTest(bad=bad):
                self.report(self.log().replace(RESULT, bad, 1))
        self.report(self.log().replace("selection 01-Pages,", "selection 03-Word,", 1))
        self.report(self.log().replace(shot("Imported"), "", 1))
        self.report(self.log().replace(shot("Imported"), shot("Imported", "03-Word"), 1))
        self.report(self.log().replace(shot("Imported"), shot("Failure") + "\n" + shot("Imported"), 1))

    def test_each_required_case_must_pass_exactly_once(self):
        log = self.log()
        for name, body in self.bodies.items():
            with self.subTest(name=name):
                block = case(name, body)
                self.report(log.replace(block, ""))
                self.report(log + block)
                self.report(log.replace(block, case(name, body, "skipped")))
                self.report(log.replace(block, case(name, body, "failed")))
                self.report(log.replace(block, block.splitlines()[0] + "\n"))


if __name__ == "__main__":
    unittest.main()
