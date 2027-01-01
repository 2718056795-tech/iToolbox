"""Audit one serial import test run. Use its imports-log/navigation.log or gh run view --log.

Additional check for first-try delivery of synthetic documents. This never
retries Files or uses a document path. The XCTest itself checks body content.
An incomplete trace is inconclusive and causes this check to exit nonzero.
Use the strict rule for the draft. Numeric rules replay historical logs,
independently of the app build number.
"""
import argparse
from datetime import datetime, time, timedelta
from pathlib import Path
import re
import sys


def check(log, version):
    if re.search(r"^imports\t", log, re.M):
        log = "\n".join(line for line in log.splitlines() if line.startswith("imports\t"))
    if version in DIRECT_BY_VERSION:
        return current(log, version)
    # The tool exports only time-of-day plus a fixed vocabulary. A test can
    # cross midnight, and each serial log covers less than a full day.
    events = [(datetime.strptime(t, "%H:%M:%S.%f").time(), event)
              for t, event in re.findall(r"(\d\d:\d\d:\d\d\.\d+) ITB_PICKER ([a-z-]+)", log)]
    samples = {"PDFThroughFiles": "01-Pages", "WordThroughFiles": "03-Word",
               "TextThroughFiles": "04-Windows", "TextThroughHostedDirectButton": "04-Windows",
               "TextThroughFilesAfterCancellingOpen": "04-Windows"}
    first, next_mode = {"45": ("open", "copy"), "46": ("copy", "open"), "47": ("copy", "copy")}[version]
    all_ok = True
    for name, filename in samples.items():
        test = re.escape(f"Test Case '-[NavigationTests.FileImportTests testNotesFrom{name}]'")
        begin = test + r" started\."
        pattern = begin + r"(.*?)" + test + r" (\w+) \(([\d.]+) seconds\)"
        cases = re.findall(pattern, log, re.S)
        if len(cases) != 1 or len(re.findall(begin, log)) != 1:
            print(name, "CHECK missing or repeated case")
            all_ok = False
            continue
        body, status, duration = cases[0]
        timestamp = re.search(r"Start Test at ([\d-]+ [\d:.]+)", body)
        if not timestamp:
            print(name, "CHECK no start time")
            all_ok = False
            continue
        start = datetime.fromisoformat(timestamp[1])
        end = start + timedelta(seconds=float(duration))
        if start.date() == end.date():
            flow = [e for t, e in events if start.time() <= t < end.time()]
        else:
            flow = [e for t, e in events if t >= start.time() or t < end.time()]
        reopen = name.endswith("AfterCancellingOpen")
        expected = [f"present-{first}", "confirm-one", "presented"]
        if reopen:
            expected.extend(["cancel", f"present-{next_mode}", "confirm-one", "presented"])
        expected.extend(["picked", "receive", "note-copy", "note-convert", "note-ready"])
        taps = re.findall(r'Tap "((?:0[1-6]-|打开|Open|取消|Cancel)[^"]*)" (?:Cell|Button)', body)
        ok = (status == "passed" and flow == expected and len(taps) == 2 + int(reopen)
              and taps[-2].startswith(filename) and taps[-1].startswith(("打开", "Open"))
              and (not reopen or taps[0] in ("取消", "Cancel"))
              and not re.search(r"iToolbox-Files-.*-(?:Retry|Reopened|ColdStart|Failure)'", body))
        print(name, "PASS" if ok else "CHECK", status, *flow)
        all_ok &= ok
    return all_ok


DIRECT = {
    "PDFThroughFiles": "01-Pages",
    "PDFThroughFilesAfterCancellingOpen": "01-Pages",
    "PDFThroughHostedFiles": "01-Pages",
    "NotesFromTextThroughFiles": "04-Windows",
    "NotesFromTextThroughFilesAfterCancellingOpen": "04-Windows",
    "NotesFromTextThroughHostedDirectButton": "04-Windows",
    "NotesFromWordThroughFiles": "03-Word",
    "NotesFromPDFThroughFiles": "01-Pages",
    "WirelessDriveThroughFiles": "03-Word",
    "TransparentPNGThroughFilesProducesPDF": "07-Transparent",
    "ZemaxThroughFiles": "05-Zemax",
    "CodeVThroughHostedFiles": "06-CodeV",
}
WORD_IMPORT = "PDFToWordThroughFiles"
DIRECT_58 = {**DIRECT, WORD_IMPORT: "01-Pages"}
CONFIRMED_NOTES = {
    "NotesFromPDFWithOpen": "01-Pages",
    "NotesFromWordWithOpen": "03-Word",
    "NotesFromTextWithOpen": "04-Windows",
    "NotesFromTextThroughHostedWithOpen": "04-Windows",
    "NotesFromTextWithOpenAfterCancellingOpen": "04-Windows",
}
DIRECT_60 = {**DIRECT_58, **CONFIRMED_NOTES}
DIRECT_BY_VERSION = {"53": DIRECT, "57": DIRECT, "58": DIRECT_58, "59": DIRECT_58,
                     "60": DIRECT_60, "61": DIRECT_60, "strict": DIRECT_60}
RULES_61 = ("61", "strict")
OTHERS = ("PDFThroughSystemFolderGrant", "NotesFromTextThroughSystemFolderGrant",
          "WirelessDrivePasteWithoutSystemPicker")
# Separate XCTest paths. Neither can replace a failed primary import.
ALTERNATIVES = ("NotesFromTextWithOneTimeConfirmationKeepsTap",
                "NotesHostedFolderAfterTwoCancelledFileRequests")


def picker_events(body, duration, events):
    """navigation.sh appends optional simulator diagnostics after XCTest exits."""
    inline = re.findall(r"\bITB_PICKER ([a-z-]+)", body)
    start = re.search(r"Start Test at (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d(?:\.\d+)?)", body)
    if inline or not (events and start and duration):
        return inline
    clock = datetime.fromisoformat(start[1])
    span = timedelta(seconds=float(duration))
    return [event for stamp, event in events
            if (datetime.combine(clock.date(), stamp) - clock) % timedelta(days=1) < span]


def note_sequence(name, body, actions, version):
    """Match each screenshot to this case and interleave it with the actual actions."""
    planned = name.endswith("AfterCancellingOpen")
    confirmed = name in CONFIRMED_NOTES
    screen = ("Hosted" if "ThroughHosted" in name else "") + ("ConfirmedNotes" if confirmed else "Notes")
    if planned:
        screen += "-Reopen"
    prefix = f"iToolbox-Files-{screen}-{DIRECT_BY_VERSION[version][name]}-"
    steps = []
    for shot in re.finditer(r"iToolbox-Files-[^'\n]*?-(ConfirmHint|BeforeCancel|OpenHint|Picker|Tapped|"
                            r"Selected|Imported)(?=['\s]|$)", body):
        if shot[0] != prefix + shot[1]:
            return False
        steps.append((shot.start(), shot[1]))
    for action, matches in actions.items():
        steps.extend((match.start(), action) for match in matches)

    expected = ["ConfirmHint"] if confirmed else []
    if planned:
        expected.extend(["BeforeCancel", "reopen"])
        # reopenPicker("cancel") checks the retry hint for both Notes modes.
        # Historical v60 logs allowed this attachment to be absent.
        if version in RULES_61 or any(step == "OpenHint" for _, step in steps):
            expected.append("OpenHint")
    expected.extend(["Picker", "selection", "tap"])
    if confirmed:
        expected.extend(["Tapped", "Selected"])
    elif not planned:
        expected.append("Tapped")
    elif version == "strict" or any(step == "Selected" for _, step in steps):
        # The original tap-mode cancellation path does not capture Tapped.
        expected.append("Selected")
    # Some XCTest logs omit the localized system button label altogether.
    if actions["open"] and (confirmed or planned):
        expected.append("open")
    expected.extend(["result", "Imported"])
    return [step for _, step in sorted(steps)] == expected


def audit_direct(name, body, flow, version):
    """Record retry evidence even if a subsequent tap fails before the final print."""
    direct = DIRECT_BY_VERSION[version]
    confirmed = name in CONFIRMED_NOTES
    planned = name.endswith("AfterCancellingOpen")
    single_note = version != "53" and name.startswith("Notes") and not planned and not confirmed
    stages = list(re.finditer(
        r"iToolbox-Files-[^'\n]*?-(ColdStart|Retry|Reopened|Failure|BeforeCancel|Selected|Imported)\b", body))
    markers = [stage[1] for stage in stages]
    attempts = list(re.finditer(r"Synthetic Files reopen: reason=(\w+)", body))
    selections = list(re.finditer(r"Synthetic Files selection ([\w-]+),", body))
    problems = []
    if version == "strict" and single_note:
        # Count even truncated tap lines. Only a complete point proves a tap.
        taps = list(re.finditer(r"\bFiles (?:grid|list) tap\b([^\r\n]*)", body))
        number = r"\d+(?:\.\d+)?"
        point = rf" +(?:\({number}, *{number}\)|CGPoint\(x: {number}, y: {number}\)) *"
        if any(not re.fullmatch(point, tap[1]) for tap in taps):
            problems.append("tap-point")
    else:
        taps = list(re.finditer(r"Files (?:grid|list) tap ", body))
    results = list(re.finditer(
        r"Synthetic Files result: selections=([1-9]\d*) extraConfirmations=(0|[1-9]\d*)(?=\s|$)", body))
    # XCTest prints the identifier or a localized label. These are additional
    # signs of a retry, never mandatory proof of tapping a particular control.
    opens = list(re.finditer(r'Tap "(?:打开|Open|选取|Choose|选择|Select|添加|Add|完成|Done)'
                             r'(?:\s*[（(]?[0-9]+[^"]*)?" Button', body))
    presents = re.findall(r'Tap "(?:pdf-import|notes-import|media-files|drive-import|optics-import|document-files)" Button', body)
    retries = []
    # The counters start after cold-start recovery. A planned cancellation
    # must precede the first selection.
    planned_cancel = (planned and len(attempts) == 1 and attempts[0][1] == "cancel"
                      and selections and attempts[0].start() < selections[0].start()
                      and any(s[1] == "BeforeCancel" and s.start() < attempts[0].start() for s in stages))
    if planned and not planned_cancel:
        problems.append("planned-cancel")
    # reopenPicker records a screenshot after *every* presentation. A planned
    # cancellation has its own named screenshot, between Cancel and the first
    # selection. Anything else (including a duplicate) is still a recovery.
    reopened = [s for s in stages if s[1] == "Reopened"]
    screen = "ConfirmedNotes" if confirmed else "Notes" if name.startswith("Notes") else "PDF"
    planned_shot = (planned_cancel and len(reopened) == 1 and markers.count("BeforeCancel") == 1
                    and attempts[0].end() < reopened[0].start() < selections[0].start()
                    and reopened[0][0] == f"iToolbox-Files-{screen}-Reopen-{direct[name]}-Reopened")
    if ("ColdStart" in markers or (reopened and not planned_shot) or len(presents) > 1 + planned or
            (attempts and not planned_cancel) or
            sum(e in ("present-copy", "present-open") for e in flow) > 1 + planned or
            flow.count("cancel") > planned):
        retries.append("reopen")
    if "Retry" in markers or (version == "strict" and re.search(r"iToolbox-Files-[^'\n]*-RetryHint\b", body)):
        retries.append("retry")
    if len(selections) > 1 or len(taps) > 1 or any(result[1] != "1" for result in results):
        retries.append("reselection")
    # Only the original single-tap path treats the first Open as extra.
    # The planned reopen and the v60 default each allow one confirmation.
    if ((single_note and (opens or "Selected" in markers)) or len(opens) > 1
            or markers.count("Selected") > 1 or any(result[2] != "0" for result in results)):
        retries.append("extra-confirmation")

    if len(selections) != 1 or selections[0][1] != direct[name] or body.count("Synthetic Files selection ") != 1:
        problems.append("selection")
    if body.count("Synthetic Files reopen:") != len(attempts):
        problems.append("invalid-reopen")
    if (len(results) != 1 or body.count("Synthetic Files result:") != 1 or
            (selections and results[0].start() < selections[0].start())):
        problems.append("result")
    if markers.count("BeforeCancel") != int(planned) or any(
            stage[1] == "BeforeCancel" and selections and stage.start() > selections[0].start() for stage in stages):
        problems.append("unexpected-cancellation")
    imported = [s for s in stages if s[1] == "Imported"]
    if ("Failure" in markers or len(imported) != 1 or
            not imported[0][0].endswith("-" + direct[name] + "-Imported") or
            (results and imported[0].start() < results[0].start())):
        problems.append("import")
    if name == WORD_IMPORT:
        previews = list(re.finditer(r"iToolbox-Files-Word-01-Pages-WordPreview\b", body))
        if (len(previews) != 1 or len(imported) != 1 or previews[0].start() <= imported[0].start()
                or len(taps) != 1):
            problems.append("word-preview")
    if (confirmed or (version in RULES_61 and planned and name.startswith("Notes"))
            or (version == "strict" and single_note)):
        actions = {"reopen": attempts, "selection": selections, "tap": taps, "open": opens, "result": results}
        if not note_sequence(name, body, actions, version):
            problems.append("tap-order" if single_note else "confirmation-order")
    if (version in RULES_61 and not confirmed and not (planned and name.startswith("Notes"))
            and re.search(r"iToolbox-Files-[^'\n]*-OpenHint\b", body)):
        problems.append("unexpected-open-hint")
    # XCTest checks decoded content after Imported. Diagnostics are optional,
    # but a traced v60 confirmation must prove the mode as well as delivery.
    if flow:
        delivery = [event for event in flow if event in ("picked", "receive")]
        if delivery != ["picked", "receive"] or any(
                e in ("stale-picked", "stale-delivery", "host-dismantled", "present-folder")
                or e.endswith(("-error", "-failed", "-cancel")) for e in flow):
            problems.append("callback")
        if planned and ("cancel" not in flow or
                        ("picked" in flow and flow.index("picked") < flow.index("cancel"))):
            problems.append("cancel-order")
        # 53–56 ask for in-place access first. 57 and later request the provider
        # copy first. No version permits a silent second picker.
        if name.startswith("Notes") and (confirmed or "single-one" in flow or "confirm-one" in flow):
            modes = [s for s in flow if s in ("present-open", "present-copy",
                                               "single-one", "confirm-one", "picked", "cancel")]
            first, alternate = ("open", "copy") if version == "53" else ("copy", "open")
            expected = [f"present-{first}", "confirm-one" if confirmed else "single-one"]
            if planned:
                expected.extend(["cancel", f"present-{alternate}", "confirm-one"])
            if (confirmed or not retries) and modes != expected + ["picked"]:
                problems.append("selection-mode")
    return retries, problems


def current(log, version):
    # Pair only adjacent XCTest boundaries. Never borrow a result from the
    # next test or count a successful rerun of a failed or truncated case.
    boundaries = list(re.finditer(
        r"Test Case '-\[NavigationTests\.FileImportTests test(\w+)\]' "
        r"(started\.|(?:passed|failed|skipped)(?= \())(?: \((\d+(?:\.\d+)?) seconds\))?", log))
    events = [(time.fromisoformat(stamp), event)
              for stamp, event in re.findall(r"(\d\d:\d\d:\d\d(?:\.\d+)?) ITB_PICKER ([a-z-]+)", log)]
    first = recovered = other = failed = callback_issues = 0
    retry_cases = 0
    retry_imported = {"passed": 0, "failed": 0}
    counts = {}
    direct = DIRECT_BY_VERSION[version]
    alternatives = ALTERNATIVES if version == "strict" else ()
    alternative_passes = 0
    has_diagnostics = re.search(r"\bITB_PICKER [a-z-]+", log) is not None
    for name in (*direct, *OTHERS, *alternatives):
        indexes = [i for i, match in enumerate(boundaries) if match[1] == name]
        if (len(indexes) != 2 or indexes[1] != indexes[0] + 1 or
                boundaries[indexes[0]][2] != "started." or boundaries[indexes[1]][2] == "started." or
                (version == "strict" and not boundaries[indexes[1]][3])):
            print(name, "CHECK missing, repeated or incomplete test")
            failed += name in direct
            continue
        start, end = (boundaries[i] for i in indexes)
        status = end[2]
        if name in OTHERS or name in alternatives:
            print(name, "PASS" if status == "passed" else "CHECK " + status)
            if name in alternatives:
                alternative_passes += status == "passed"
            else:
                other += status == "passed"
            continue
        body = log[start.end():end.start()]
        flow = picker_events(body, end[3], events)
        retries, problems = audit_direct(name, body, flow, version)
        if name in CONFIRMED_NOTES and has_diagnostics and not flow:
            problems.append("callback")
        callback_issues += "callback" in problems
        for reason in retries:
            counts[reason] = counts.get(reason, 0) + 1
        # Imported follows the result counters but precedes content checks and
        # the first-selection assertion. Count the UI milestone once per case
        # independently of the XCTest verdict and never grant first-try credit.
        if version in RULES_61 and retries:
            retry_cases += 1
            if status in retry_imported and not {"selection", "result", "import"}.intersection(problems):
                retry_imported[status] += 1
        if status != "passed" or problems:
            failed += 1
            print(name, "CHECK", status, *retries, *problems)
        elif retries:
            recovered += 1
            print(name, "RETRY", *retries)
        else:
            first += 1
            print(name, "FIRST")
    print(f"Direct first selection {first}/{len(direct)}, recovered {recovered}, folder or paste {other}/{len(OTHERS)}")
    print("Direct failed or inconclusive", failed, "callback issues", callback_issues, "retry evidence by case", counts)
    if version in RULES_61:
        reached = sum(retry_imported.values())
        print(f"Retry cases {retry_cases}, reached Imported {reached} "
              f"(XCTest passed {retry_imported['passed']}, failed {retry_imported['failed']}), "
              f"unverified {retry_cases - reached}")
    if alternatives:
        print(f"Independent note alternatives {alternative_passes}/{len(alternatives)}")
    return first == len(direct) and other == len(OTHERS) and alternative_passes == len(alternatives)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("version", choices=["45", "46", "47", *DIRECT_BY_VERSION])
    args = parser.parse_args()
    sys.exit(0 if check(args.log.read_text(errors="replace"), args.version) else 1)
