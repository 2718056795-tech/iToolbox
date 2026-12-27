"""Audit one serial import test run. Use its imports-log/navigation.log or gh run view --log.

Additional check for first-try delivery of synthetic documents. This never
retries Files or uses a document path. The XCTest itself checks body content.
An incomplete trace is inconclusive and causes this check to exit nonzero.
"""
import argparse
from datetime import datetime, timedelta
from pathlib import Path
import re
import sys


def check(log, version):
    if re.search(r"^imports\t", log, re.M):
        log = "\n".join(line for line in log.splitlines() if line.startswith("imports\t"))
    if version == "53":
        return current(log)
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


def current(log):
    """Pair confirmation counters with the same test's final assertion.

    Only test names and numeric counters enter the report. Both cancellation
    tests cancel before making their first actual selection. Directory grants
    and paste use other controls and have no tap counter.
    """
    direct = ("PDFThroughFiles", "PDFThroughFilesAfterCancellingOpen", "PDFThroughHostedFiles",
              "NotesFromTextThroughFiles", "NotesFromTextThroughFilesAfterCancellingOpen",
              "NotesFromTextThroughHostedDirectButton", "NotesFromWordThroughFiles",
              "NotesFromPDFThroughFiles", "WirelessDriveThroughFiles",
              "TransparentPNGThroughFilesProducesPDF", "ZemaxThroughFiles", "CodeVThroughHostedFiles")
    others = ("PDFThroughSystemFolderGrant", "NotesFromTextThroughSystemFolderGrant",
              "WirelessDrivePasteWithoutSystemPicker")
    first = retried = other = 0
    for name in direct + others:
        test = re.escape(f"Test Case '-[NavigationTests.FileImportTests test{name}]'")
        blocks = re.findall(test + r" started\.(.*?)" + test + r" (passed|failed|skipped) \(", log, re.S)
        if len(blocks) != 1 or len(re.findall(test + r" started\.", log)) != 1:
            print(name, "CHECK missing or repeated test")
            continue
        body, status = blocks[0]
        if status != "passed":
            print(name, "CHECK", status)
            continue
        if name in others:
            print(name, "PASS")
            other += 1
            continue
        counters = re.findall(r"Synthetic Files result: selections=(\d+) extraConfirmations=(\d+)", body)
        if len(counters) != 1 or counters[0][0] == "0":
            print(name, "CHECK invalid or missing result")
            continue
        selected, extra = counters[0]
        if selected == "1" and extra == "0":
            first += 1
            print(name, "FIRST")
        else:
            retried += 1
            print(name, "RETRY selections", selected, "extra confirmations", extra)
    print(f"Direct first selection {first}/{len(direct)}, recovered {retried}, folder or paste {other}/{len(others)}")
    return first == len(direct) and other == len(others)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("version", choices=["45", "46", "47", "53"])
    args = parser.parse_args()
    sys.exit(0 if check(args.log.read_text(errors="replace"), args.version) else 1)
