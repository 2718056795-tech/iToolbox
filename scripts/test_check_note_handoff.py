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
WITH_OPEN = "NotesFromPDFWithOpen"
REOPEN = "NotesFromTextWithOpenAfterCancellingOpen"
SINGLE_TAP = (NOTES, "NotesFromTextThroughHostedDirectButton",
              "NotesFromWordThroughFiles", "NotesFromPDFThroughFiles")
ALTERNATIVES = ("NotesFromTextWithOneTimeConfirmationKeepsTap",
                "NotesHostedFolderAfterTwoCancelledFileRequests")
CONFIRMED = {
    WITH_OPEN: ("ConfirmedNotes", "01-Pages"),
    "NotesFromWordWithOpen": ("ConfirmedNotes", "03-Word"),
    "NotesFromTextWithOpen": ("ConfirmedNotes", "04-Windows"),
    "NotesFromTextThroughHostedWithOpen": ("HostedConfirmedNotes", "04-Windows"),
    REOPEN: ("ConfirmedNotes-Reopen", "04-Windows"),
}
RESULT = "Synthetic Files result: selections=1 extraConfirmations=0"


def shot(stage, filename="01-Pages", screen="PDF"):
    return f"    t = 10.00s Added attachment named 'iToolbox-Files-{screen}-{filename}-{stage}'"


def trace(*events):
    return "\n".join("ITB_PICKER " + event for event in events)


def case(name, body, status="passed"):
    test = f"Test Case '-[NavigationTests.FileImportTests test{name}]'"
    return f"{test} started.\n{body}\n{test} {status} (20.000 seconds).\n"


class HandoffTests(unittest.TestCase):
    def setUp(self):
        self.bodies = {}
        for name, filename in audit["DIRECT"].items():
            actions = []
            screen = "HostedNotes" if "ThroughHosted" in name else "Notes"
            if name == CANCEL:
                screen += "-Reopen"
            if not name.startswith("Notes"):
                screen = "PDF"

            def capture(stage):
                return shot(stage, filename, screen)

            if name.endswith("AfterCancellingOpen"):
                actions.extend([capture("BeforeCancel"), "Synthetic Files reopen: reason=cancel"])
                if name == CANCEL:
                    actions.append(capture("OpenHint"))
            actions += [capture("Picker"), f"Synthetic Files selection {filename}, visible frame (0, 0)"]
            if name not in ("ZemaxThroughFiles", "CodeVThroughHostedFiles"):
                actions += ["Files grid tap (10, 5)"]
                if not name.startswith("Notes") or name.endswith("AfterCancellingOpen"):
                    actions += [capture("Selected")]
                else:
                    actions += [capture("Tapped")]
            actions += [RESULT, capture("Imported")]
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

    def add_60_cases(self):
        self.bodies["PDFToWordThroughFiles"] = (self.bodies[PDF].replace("Files-PDF-", "Files-Word-")
                                               + "\n" + shot("WordPreview", screen="Word"))
        for name, (screen, filename) in CONFIRMED.items():
            def capture(stage):
                return shot(stage, filename, screen)

            actions = [capture("ConfirmHint")]
            if name == REOPEN:
                actions.extend([capture("BeforeCancel"), "Synthetic Files reopen: reason=cancel", capture("OpenHint")])
            actions.extend([capture("Picker"), f"Synthetic Files selection {filename}, visible frame (0, 0)",
                            "Files list tap (12, 7)" if "Hosted" in name else "Files grid tap (10, 5)",
                            capture("Tapped"), capture("Selected"), RESULT, capture("Imported")])
            self.bodies[name] = "\n".join(actions)

    def add_strict_cases(self):
        self.add_60_cases()
        self.bodies.update(dict.fromkeys(ALTERNATIVES, ""))

    def test_only_the_planned_picker_can_reopen_before_the_first_selection(self):
        self.add_strict_cases()
        for name, screen in ((CANCEL, "Notes-Reopen"), (REOPEN, "ConfirmedNotes-Reopen"),
                             ("PDFThroughFilesAfterCancellingOpen", "PDF-Reopen")):
            filename = audit["DIRECT_60"][name]
            reopened = shot("Reopened", filename, screen)
            base = self.bodies[name]
            # The real helper captures Reopened after returning to Files,
            # just before the common Picker screenshot and first selection.
            before = base.rindex("\n", 0, base.index("-Picker'")) + 1
            self.assertLess(base.index("reason=cancel"), before)
            ordinary = base[:before] + reopened + "\n" + base[before:]
            for version in ("61", "strict"):
                with self.subTest(name=name, version=version):
                    self.report(self.log().replace(base, ordinary), True, version)
                    for invalid in (reopened + "\n" + base, base + "\n" + reopened,
                                    ordinary.replace(reopened, reopened + "\n" + reopened),
                                    ordinary.replace(reopened, shot("Reopened", filename, "Other")),
                                    ordinary.replace("reason=cancel", "reason=cold"),
                                    ordinary.replace("BeforeCancel", "ColdStart")):
                        self.report(self.log().replace(base, invalid), False, version)

    def test_45_to_47_keep_the_original_confirmed_transfer_modes(self):
        notes = [(name, filename) for name, filename in audit["DIRECT"].items() if name.startswith("Notes")]
        for version, first, alternate in [("45", "open", "copy"), ("46", "copy", "open"), ("47", "copy", "copy")]:
            log = ""
            for minute, (name, filename) in enumerate(notes):
                clock = f"09:{minute:02d}"
                events = ["present-" + first, "confirm-one", "presented"]
                body = f"Start Test at 2026-12-27 {clock}:00.000\n"
                if name == CANCEL:
                    body += 'Tap "Cancel" Button\n'
                    events += ["cancel", "present-" + alternate, "confirm-one", "presented"]
                events += ["picked", "receive", "note-copy", "note-convert", "note-ready"]
                log += case(name, body + f'Tap "{filename}" Cell\nTap "Open" Button')
                log += "".join(f"{clock}:{i:02d}.100 ITB_PICKER {event}\n" for i, event in enumerate(events))
            with self.subTest(version=version):
                self.report(log, True, version)
                self.report(log.replace("confirm-one", "single-one", 1), False, version)
                self.report(log.replace("note-ready", "note-error", 1), False, version)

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

    def test_60_requires_all_18_direct_and_three_other_cases(self):
        self.add_60_cases()
        log = self.log()
        report = self.report(log, True, "60")
        lines = self.report(log, True, "61").splitlines()
        self.assertEqual(lines[:-1], report.splitlines())
        self.assertEqual(lines[-1], "Retry cases 0, reached Imported 0 (XCTest passed 0, failed 0), unverified 0")
        self.assertIn("Direct first selection 18/18, recovered 0, folder or paste 3/3", report)
        self.assertEqual(report.count(" FIRST\n"), 18)
        self.assertIn("Direct first selection 13/13", self.report(log, True, "59"))
        for name, body in self.bodies.items():
            block = case(name, body)
            with self.subTest(name=name):
                self.report(log.replace(block, ""), False, "60")
                if name in CONFIRMED:
                    self.report(log + block, False, "60")
                    for status in ("failed", "skipped"):
                        self.report(log.replace(block, case(name, body, status)), False, "60")
        self.report(log.replace(shot("WordPreview", screen="Word"), ""), False, "60")
        self.bodies[NOTES] = self.bodies[NOTES].replace(RESULT, shot("Selected") + "\n" + RESULT)
        self.report(self.log(), False, "60")

    def test_60_requires_exact_screens_samples_and_order_for_confirmed_notes(self):
        self.add_60_cases()
        log = self.log()
        for name, (screen, filename) in CONFIRMED.items():
            body = self.bodies[name]
            for bad in [body.replace(screen, "Notes"), body.replace(f"selection {filename},", "selection 02-Scan,"),
                        body.replace(f"{filename}-Selected", "02-Scan-Selected"),
                        body.replace("reason=cancel", "reason=retry") if name == REOPEN else
                        "Synthetic Files reopen: reason=cancel\n" + body]:
                with self.subTest(name=name, bad=bad):
                    self.report(log.replace(case(name, body), case(name, bad)), False, "60")
        for name in (WITH_OPEN, REOPEN):
            body = self.bodies[name]
            lines = body.splitlines()
            for i, line in enumerate(lines):
                with self.subTest(name=name, line=line):
                    # OpenHint describes the retry. It cannot replace the initial ConfirmHint.
                    self.report(log.replace(body, body.replace(line, "")), line.endswith("-OpenHint'"), "60")
                    self.report(log.replace(body, body.replace(line, line + "\n" + line)), False, "60")
                    if i:
                        swapped = lines.copy()
                        swapped[i - 1], swapped[i] = swapped[i], swapped[i - 1]
                        self.report(log.replace(body, "\n".join(swapped)), False, "60")

    def test_60_confirmed_open_label_is_optional_but_recovery_never_counts(self):
        self.add_60_cases()
        original = self.bodies[WITH_OPEN]
        for label in ("打开", "Open (1)", "Ouvrir"):
            self.bodies[WITH_OPEN] = original.replace(RESULT, f'Tap "{label}" Button\n' + RESULT)
            self.report(self.log(), True, "60")
        selected = shot("Selected", screen="ConfirmedNotes")
        self.bodies[WITH_OPEN] = original.replace(selected, 'Tap "Open" Button\n' + selected)
        self.report(self.log(), False, "60")
        for evidence in ['Tap "Open" Button\nTap "打开" Button', 'Tap "notes-import" Button\n' * 2,
                         "Files list tap (5, 8)", "Synthetic Files reopen: reason=retry", shot("ColdStart"),
                         shot("Retry"), shot("Reopened"), shot("Failure")]:
            self.bodies[WITH_OPEN] = original.replace(RESULT, evidence + "\n" + RESULT)
            self.report(self.log(), False, "60")
        for counter in ("selections=2 extraConfirmations=0", "selections=1 extraConfirmations=1"):
            self.bodies[WITH_OPEN] = original.replace(RESULT, "Synthetic Files result: " + counter)
            self.assertIn("17/18, recovered 1", self.report(self.log(), False, "60"))

    def test_60_distinguishes_single_tap_and_confirmed_diagnostics(self):
        self.add_60_cases()
        for name in self.bodies:
            if not name.startswith("Notes") or name in audit["OTHERS"]:
                continue
            events = ["present-copy", "confirm-one" if name in CONFIRMED else "single-one", "presented"]
            if name in (CANCEL, REOPEN):
                events += ["cancel", "present-open", "confirm-one", "presented"]
            self.bodies[name] += "\n" + trace(*events, "picked", "receive", "note-copy", "note-convert", "note-ready")
        log = self.log()
        self.report(log, True, "60")
        self.report(log, True, "61")
        for name in (*CONFIRMED, NOTES, CANCEL):
            body = self.bodies[name]
            mode = "confirm-one" if name in CONFIRMED else "single-one"
            other = "single-one" if name in CONFIRMED else "confirm-one"
            bad = [body.replace(mode, other, 1), body.replace("present-copy", "present-open", 1),
                   body.replace(trace("picked", "receive"), trace("receive", "picked")),
                   body.replace(trace("receive"), trace("receive", "receive")),
                   body + "\n" + trace("stale-delivery")]
            if name in CONFIRMED:
                bad += [body.split("ITB_PICKER")[0], body.replace(trace("confirm-one"), ""),
                        body.replace(trace("present-copy"), "")]
            if name in (CANCEL, REOPEN):
                bad += [body.replace(trace("cancel"), ""), body.replace("present-open", "present-copy"),
                        body.replace(trace("cancel", "present-open"), trace("present-open", "cancel"))]
            for changed in bad:
                with self.subTest(name=name, changed=changed):
                    self.report(log.replace(case(name, body), case(name, changed)), False, "60")

    def test_60_scopes_appended_diagnostics_to_each_new_case(self):
        self.add_60_cases()
        diagnostics = []
        for i, name in enumerate(CONFIRMED):
            clock = f"08:{i:02d}"
            self.bodies[name] = f"Start Test at 2026-12-27 {clock}:00.000\n" + self.bodies[name]
            events = ["present-copy", "confirm-one"]
            if name == REOPEN:
                events += ["cancel", "present-open", "confirm-one"]
            events += ["picked", "receive"]
            diagnostics.extend(f"{clock}:{j:02d}.500 ITB_PICKER {event}" for j, event in enumerate(events))
        log = self.log() + "\n".join(diagnostics)
        self.report(log, True, "60")
        self.report(log.replace("08:00:03.500", "08:00:20.000"), False, "60")
        self.report(log.replace("08:00:01.500 ITB_PICKER confirm-one", ""), False, "60")

    def test_61_requires_open_hint_only_after_planned_notes_cancellation(self):
        self.add_60_cases()
        log = self.log()
        self.report(log, True, "61")
        for name, screen in [(CANCEL, "Notes-Reopen"), (REOPEN, "ConfirmedNotes-Reopen")]:
            body = self.bodies[name]
            hint = shot("OpenHint", "04-Windows", screen)
            missing = body.replace(hint, "")
            self.report(log.replace(body, missing), True, "60")
            for bad in (missing, hint + "\n" + missing, missing + "\n" + hint,
                        body.replace(hint, hint + "\n" + hint),
                        body.replace(hint, shot("OpenHint", "01-Pages", screen)),
                        body.replace(hint, shot("OpenHint", "04-Windows", "Notes"))):
                with self.subTest(name=name, bad=bad):
                    report = self.report(log.replace(body, bad), False, "61")
                    self.assertIn(name + " CHECK passed confirmation-order", report)
        for name in (NOTES, WITH_OPEN, "PDFThroughFilesAfterCancellingOpen"):
            body = self.bodies[name]
            self.report(log.replace(body, shot("OpenHint") + "\n" + body), False, "61")

    def test_61_reselection_reaches_imported_before_xctest_fails(self):
        self.add_60_cases()
        body = self.bodies[WITH_OPEN]
        retry = "\n".join(['Tap "打开" Button', shot("WaitingForReturn", screen="ConfirmedNotes"),
                           "Synthetic Files reopen: reason=retry", 'Tap "notes-import" Button',
                           "Files grid tap (10, 5)", 'Tap "打开" Button',
                           "Synthetic Files result: selections=2 extraConfirmations=1"])
        recovered = body.replace(RESULT, retry)
        log = self.log().replace(case(WITH_OPEN, body), case(WITH_OPEN, recovered, "failed"))
        report = self.report(log, False, "61")
        self.assertIn("Direct first selection 17/18, recovered 0, folder or paste 3/3", report)
        self.assertIn("Direct failed or inconclusive 1 callback issues 0 retry evidence by case "
                      "{'reopen': 1, 'reselection': 1, 'extra-confirmation': 1}", report)
        self.assertIn("Retry cases 1, reached Imported 1 (XCTest passed 0, failed 1), unverified 0", report)
        self.assertNotIn(WITH_OPEN + " FIRST", report)

    def test_61_extra_confirmation_and_unfinished_retry_are_separate_cases(self):
        self.add_60_cases()
        log = self.log()
        for name, status in [(NOTES, "failed"), (WITH_OPEN, "passed")]:
            body = self.bodies[name]
            repeated = body.replace("extraConfirmations=0", "extraConfirmations=1")
            log = log.replace(case(name, body), case(name, repeated, status))
        body = self.bodies[PDF]
        incomplete = body.split(RESULT)[0] + "Synthetic Files reopen: reason=retry\n" + shot("Failure")
        log = log.replace(case(PDF, body), case(PDF, incomplete, "failed"))
        report = self.report(log, False, "61")
        self.assertIn("Direct first selection 15/18, recovered 1, folder or paste 3/3", report)
        self.assertIn("Retry cases 3, reached Imported 2 (XCTest passed 1, failed 1), unverified 1", report)

    def test_61_requires_result_and_matching_imported_evidence_for_recovery(self):
        self.add_60_cases()
        body = self.bodies[NOTES]
        retry = body.replace(RESULT, "Synthetic Files reopen: reason=retry\nFiles list tap (10, 5)\n"
                             "Synthetic Files result: selections=2 extraConfirmations=0")
        imported = shot("Imported", "04-Windows", "Notes")
        for bad in (retry.replace(imported, ""), retry.replace(imported, shot("Imported")),
                    retry.replace(imported, imported + "\n" + imported),
                    imported + "\n" + retry.replace(imported, ""),
                    retry.replace("selections=2", "selections=0"), retry + "\n" + shot("Failure")):
            with self.subTest(bad=bad):
                log = self.log().replace(case(NOTES, body), case(NOTES, bad, "failed"))
                report = self.report(log, False, "61")
                self.assertIn("Retry cases 1, reached Imported 0 (XCTest passed 0, failed 0), unverified 1", report)

    def test_strict_requires_one_ordered_tap_and_matching_screens_per_note(self):
        self.add_strict_cases()
        log = self.log()
        report = self.report(log, True, "strict")
        self.assertIn("Direct first selection 18/18, recovered 0, folder or paste 3/3", report)
        self.assertIn("Independent note alternatives 2/2", report)
        self.assertEqual(report.count(" FIRST\n"), 18)
        for name in SINGLE_TAP:
            body = self.bodies[name]
            lines = body.splitlines()
            self.assertEqual(len(lines), 6)
            self.report(log.replace(body, body.replace("grid tap", "list tap")), True, "strict")
            missing = log.replace(body, "\n".join(lines[:2] + lines[4:]))
            self.report(missing, True, "61")  # Preserve the historical rule.
            self.assertIn(name + " CHECK passed tap-order", self.report(missing, False, "strict"))
            for i, line in enumerate(lines):
                with self.subTest(name=name, line=line):
                    self.report(log.replace(body, body.replace(line, "")), False, "strict")
                    self.report(log.replace(body, body.replace(line, line + "\n" + line)), False, "strict")
                    if i:
                        swapped = lines.copy()
                        swapped[i-1], swapped[i] = swapped[i], swapped[i-1]
                        self.report(log.replace(body, "\n".join(swapped)), False, "strict")
            for stage in ("Picker", "Tapped", "Imported"):
                bad = body.replace("-" + stage, "-02-Scan-" + stage)
                self.report(log.replace(body, bad), False, "strict")
            self.report(log.replace(body, body.replace("Notes-", "ConfirmedNotes-")), False, "strict")

    def test_strict_rejects_incomplete_tap_points(self):
        self.add_strict_cases()
        body = self.bodies[NOTES]
        valid = ("(12.5, 47.0)", "CGPoint(x: 12.5, y: 47.0)")
        for point in (*valid, "", "(10,", "???", "(10, 5)\nFiles list tap"):
            with self.subTest(point=point):
                changed = body.replace("(10, 5)", point)
                self.report(self.log().replace(body, changed), point in valid, "strict")

    def test_strict_never_credits_recovery_or_a_rerun_as_first(self):
        self.add_strict_cases()
        log = self.log()
        body = self.bodies[NOTES]
        for evidence in ('Tap "打开" Button', shot("Selected", "04-Windows", "Notes"),
                         shot("RetryHint", "04-Windows", "Notes"),
                         "Synthetic Files reopen: reason=retry", "Files list tap (10, 5)"):
            changed = body.replace(RESULT, evidence + "\n" + RESULT)
            report = self.report(log.replace(body, changed), False, "strict")
            self.assertIn("Retry cases 1", report)
            self.assertNotIn(NOTES + " FIRST", report)
        retry = body.replace("selections=1", "selections=2").replace("extraConfirmations=0", "extraConfirmations=1")
        failed = log.replace(case(NOTES, body), case(NOTES, retry, "failed"))
        report = self.report(failed, False, "strict")
        self.assertIn("17/18, recovered 0", report)
        self.assertIn("reached Imported 1 (XCTest passed 0, failed 1)", report)
        self.assertIn("Independent note alternatives 2/2", report)
        self.assertNotIn(NOTES + " FIRST", self.report(failed + case(NOTES, body), False, "strict"))

    def test_strict_keeps_confirmation_cancel_and_independent_xctest_requirements(self):
        self.add_strict_cases()
        log = self.log()
        for name, stage in [(CANCEL, "OpenHint"), (REOPEN, "OpenHint"), (WITH_OPEN, "ConfirmHint")]:
            body = self.bodies[name]
            self.report(log.replace(body, body.replace(stage, "Tapped")), False, "strict")
        missing = log.replace(shot("Selected", "04-Windows", "Notes-Reopen"), "")
        self.report(missing, True, "61")
        self.report(missing, False, "strict")
        for name in (NOTES, *ALTERNATIVES):
            block = case(name, self.bodies[name])
            for change in ("", block + block, block.replace("passed", "failed"), block.replace("passed", "skipped"),
                           block.split("20.000")[0], block.replace("passed", "failed") + block):
                with self.subTest(name=name, change=change):
                    self.report(log.replace(block, change), False, "strict")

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
