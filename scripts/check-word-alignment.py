"""Run with python3 scripts/check-word-alignment.py. Requires swiftc, python-docx,
PyMuPDF and LibreOffice. Only the Swift tests' synthetic pages enter the writer.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

import fitz
from docx import Document
from word_sources import sources


ROOT = Path(__file__).resolve().parents[1]


def export(work):
    executable = work / "export"
    subprocess.run(["swiftc", "-j", "2", "-module-cache-path", work / "modules",
                    "-D", "WORD_ALIGNMENT_PRINT", *sources(),
                    ROOT / "Tests/WordAlignmentTests.swift", "-o", executable],
                   cwd=work, env=dict(os.environ, TMPDIR=str(work)), check=True, timeout=180)
    subprocess.run([executable], cwd=work, check=True, timeout=30)


def check_doc(path, edited=False, cleared=False):
    doc = Document(path)
    table, = doc.tables
    assert len(doc.sections) == 4
    assert table.cell(0, 0)._tc is table.cell(0, 2)._tc, "Title must span the grid"
    assert table.cell(2, 1)._tc is not table.cell(2, 2)._tc, "Quantity overwrites amount"
    assert [[c.text for c in r.cells] for r in table.rows] == [
        ["Invoice"] * 3, ["Item", "Qty", "Amount"],
        ["Shipping", "2" if edited else "", "12,345,678.90"],
        ["Sale", "50", "2,456.00"], ["Freight", "1", "96.87" if edited else ""]]
    footers = ["".join(p.text for p in s.footer.paragraphs) for s in doc.sections]
    total = "" if cleared else ("Total\t91.55" if edited else "Total\t69.12")
    assert footers == ["TOTAL\t12\t" + ("78.90" if edited else "34.56"), total, "", total], footers
    return doc


def edit(work):
    doc = check_doc(work / "alignment.docx")
    # Type in the existing empty paragraphs. Replacing cell.text would erase
    # the paragraph formatting we need to test.
    table, = doc.tables
    table.cell(2, 1).paragraphs[0].add_run("2")
    table.cell(4, 2).paragraphs[0].add_run("96.87")
    for section in doc.sections:
        for p in section.footer.paragraphs:
            for run in p.runs:
                if run.text:
                    run.text = run.text.replace("34.56", "78.90").replace("69.12", "91.55")
    doc.save(work / "edited.docx")
    doc = check_doc(work / "edited.docx", edited=True)
    for i in (1, 3):
        for p in doc.sections[i].footer.paragraphs:
            for run in p.runs:
                if run.text:  # Leave the independent drawing run intact.
                    run.text = ""
    doc.save(work / "cleared.docx")
    check_doc(work / "cleared.docx", edited=True, cleared=True)
    print("PASS native title span, independent editable cells and four section footers after reopen")


def baseline(page, value):
    spans = [s for b in page.get_text("dict")["blocks"] for line in b.get("lines", [])
             for s in line["spans"] if s["text"].strip() == value]
    assert len(spans) == 1, (value, spans)
    return spans[0]["origin"][1]


def check_ledger(page, edited):
    def box(value):
        hits = [fitz.Rect(w[:4]) for w in page.get_text("words") if w[4] == value]
        assert len(hits) == 1, (value, hits)
        return hits[0]

    qty, amount = box("12"), box("78.90" if edited else "34.56")
    assert abs(qty.x1 - 441) < 2 and abs(amount.x0 - 448.9) < 2, (qty, amount)
    assert qty.x1 < 445 < amount.x0 and abs(qty.y0 - amount.y0) < 1
    assert qty.y0 > 810 and amount.y1 < 842
    assert abs(baseline(page, "12,345,678.90") - baseline(page, "Shipping")) < 1
    assert abs(box("12,345,678.90").x1 - 460) < 2
    if edited:
        for value, label, reference in [("2", "Shipping", "50"), ("96.87", "Freight", "2,456.00")]:
            assert abs(baseline(page, value) - baseline(page, label)) < 1, (value, label)
            assert abs(box(value).x1 - box(reference).x1) < 2, (value, box(value), box(reference))


def white_ink(page, left, right):
    pix = page.get_pixmap(matrix=fitz.Matrix(4, 4), clip=fitz.Rect(left, 802, right, 827), alpha=False)
    rgb = pix.samples
    return {i for i in range(0, len(rgb), 3) if min(rgb[i:i + 3]) > 215}


def check_band(page, bitmap, value):
    # Text extraction alone succeeds even if the reader paints the PNG last.
    pix = page.get_pixmap(alpha=False)
    assert max(abs(a-b) for a, b in zip(pix.pixel(300, 814), (0, 51, 102))) < 10
    assert min(pix.pixel(20, 814)) > 245 and min(pix.pixel(575, 814)) > 245
    if bitmap:
        assert len(page.get_image_info()) == 2
        assert pix.pixel(37, 805)[0] > 215 and pix.pixel(54, 84)[0] > 190
        assert pix.pixel(54, 84)[1] < 80, "Body logo disappeared"
    else:
        assert not page.get_image_info(), "Vector band was rasterized"
    label, number = white_ink(page, 50, 108), white_ink(page, 445, 535)
    if value:
        assert abs(baseline(page, value) - 819) < 2
        assert abs(baseline(page, value) - baseline(page, "Total")) < 1
        assert len(label) > 120 and len(number) > 150, (bitmap, len(label), len(number))
    else:
        assert not label and not number, "Stale white text in the background"
        assert "Total" not in page.get_text() and "91.55" not in page.get_text()
    return number


def main():
    if not __debug__:
        raise RuntimeError("Run without Python optimization so all assertions execute")
    office = shutil.which("soffice") or shutil.which("/Applications/LibreOffice.app/Contents/MacOS/soffice")
    if not office:
        raise RuntimeError("LibreOffice is required for the print checks")
    with tempfile.TemporaryDirectory(prefix="word-alignment-", dir="/tmp") as directory:
        work = Path(directory)
        export(work)
        edit(work)
        # Exercise the wider Latin fallback even on machines with Helvetica.
        # Keep all three original cases unchanged.
        for name in ("alignment", "edited"):
            doc = check_doc(work / (name + ".docx"), edited=name == "edited")
            for table in doc.tables:
                for row in table.rows:
                    for cell in row.cells:
                        for p in cell.paragraphs:
                            for run in p.runs:
                                if any(c.isdigit() for c in run.text):
                                    run.font.name = "DejaVu Sans"
            doc.save(work / (name + "-wide.docx"))
        copies = [("alignment", "69.12"), ("edited", "91.55"), ("cleared", None),
                  ("alignment-wide", "69.12"), ("edited-wide", "91.55")]
        subprocess.run([office, "-env:UserInstallation=" + (work / "lo").as_uri(), "--headless",
                        "--convert-to", "pdf", *(name + ".docx" for name, _ in copies)],
                       cwd=work, check=True, timeout=90)
        original = {}
        for name, value in copies:
            with fitz.open(work / (name + ".pdf")) as pdf:
                assert len(pdf) == 4 and not pdf.is_repaired, name
                assert all(abs(p.rect.width - 595) < 1 and abs(p.rect.height - 842) < 1 for p in pdf)
                check_ledger(pdf[0], not name.startswith("alignment"))
                assert pdf[2].get_text().strip() == "Plain" and not pdf[2].get_image_info()
                for i in (1, 3):
                    ink = check_band(pdf[i], i == 1, value)
                    if name == "alignment":
                        original[i] = ink
                    elif name == "edited":
                        assert len(ink ^ original[i]) > 100, "Printed amount did not change"
                print("PASS", name, "printed amount columns, baselines, PNG and vector footer ink, blank section")


if __name__ == "__main__":
    main()
