"""Print and re-edit only the synthetic simulator DOCX fixtures using LibreOffice."""
import argparse
import subprocess
import tempfile
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile
from xml.etree import ElementTree

import fitz
import numpy as np
from docx import Document
from PIL import Image


def rgb(page):
    pix = page.get_pixmap(matrix=fitz.Matrix(2, 2), alpha=False)
    return np.frombuffer(pix.samples, np.uint8).reshape(pix.height, pix.width, 3)


def verify_mixed(folder, name, value):
    with fitz.open(folder / (name + ".pdf")) as pdf:
        assert len(pdf) == 2
        first, second = pdf[0], pdf[1]
        assert second.rect.width > second.rect.height
        text = "".join(first.get_text().split())
        for word in ("REPORT", "A001", value):
            assert text.count(word) == 1, (name, word, text)
        other = {"17.25": "91.64", "91.64": "17.25"}[value]
        printed = ["".join(p.get_text().split()) for p in pdf]
        assert sum(p.count(value) for p in printed) == 1 and all(other not in p for p in printed), name
        cell = fitz.Rect(295, 183, 466, 225)
        assert "".join(first.get_text(clip=cell).split()) == value, "Amount moved out of its cell"
        for page, x, y in [(first, 80, 40), (second, 300, 250)]:
            red, green, blue = rgb(page)[2*y, 2*x]
            assert red > 200 and green < 60 and blue < 60, "Logo missing"
        pixels = rgb(first)
        r, g, b = pixels[220, 600]
        assert b > 200 and g < 40 and r < 40, "Blue banner missing"
        # After typesetting, this fixture has exactly two text rows and
        # no image content in the table. Checking actual printed image bounds
        # catches a second copy of a digit even if the text layer is correct.
        table = fitz.Rect(16, 150, 466, 225)
        for picture in first.get_image_info():
            assert not table.intersects(fitz.Rect(picture["bbox"])), "Residual bitmap in table"
        first.get_pixmap(matrix=fitz.Matrix(2, 2)).save(str(folder / (name + ".png")))
    print("PASS", name, "two printed pages, logos, banner, editable amount without overlays")


def verify_artwork(folder, proof):
    # Check media inside the ZIP, not only what is visible in the editor.
    with ZipFile(proof / "crop-image.docx") as doc:
        for name in doc.namelist():
            if not name.startswith("word/media/"):
                continue
            with Image.open(BytesIO(doc.read(name))) as image:
                arr = np.asarray(image.convert("RGB"))
                assert not ((arr[:, :, 0] > 200) & (arr[:, :, 1] < 90)).any(), "Hidden red pixels"
    for name in ("crop-image", "logo-curves-no-text"):
        with fitz.open(folder / (name + ".pdf")) as pdf:
            assert len(pdf) == 1
            pixels = rgb(pdf[0])
            r, g, b = (pixels[:, :, i] for i in range(3))
            assert ((g > 155) & (r < 110) & (b < 150)).sum() > 500, name
            if name.startswith("logo"):
                assert ((r > 200) & (g < 80) & (b < 80)).sum() > 100, "Circle"
                assert ((r < 80) & (g < 80) & (b > 200)).sum() > 100, "Curve"
    print("PASS crop privacy, logo and curves")


def ledger_inputs(proof, profile):
    """Check editability and the actual PNG alpha, then retype and erase amounts."""
    path = proof / "ledger.docx"
    with ZipFile(path) as archive:
        assert archive.testzip() is None
        assert b"ARCHIVE" in archive.read("word/footer1.xml")
        assert b"ARCHIVE" not in archive.read("word/document.xml")
        candidates = []
        for name in archive.namelist():
            if not name.startswith("word/media/"):
                continue
            with Image.open(BytesIO(archive.read(name))) as im:
                v = np.asarray(im.convert("RGBA"))
                alpha = v[:, :, 3]
                if ((alpha >= 108) & (alpha <= 148)).mean() > .18 and (alpha > 235).mean() > .18:
                    candidates.append(name)
        assert len(candidates) == 1, "Missing or duplicated soft mask in embedded artwork"
    original = [["ID", "AMOUNT"], ["000123", "-17.25"], ["000124", "135.60"]]
    files = [path]
    for name, values in [("ledger-edited", ("-62.84", "914.07")), ("ledger-cleared", ("", ""))]:
        document = Document(path)
        table, = document.tables
        assert [[c.text for c in row.cells] for row in table.rows] == original
        for index, value in enumerate(values, start=1):
            cell = table.cell(index, 1)
            runs = [r for p in cell.paragraphs for r in p.runs if r.text]
            assert "".join(r.text for r in runs) == original[index][1]
            runs[0].text = value
            for run in runs[1:]:
                run.clear()
        out = profile / (name + ".docx")
        document.save(out)
        assert [r.cells[1].text for r in Document(out).tables[0].rows][1:] == list(values)
        files.append(out)
    return files


def verify_ledger(folder, proof):
    with fitz.open(proof / "ledger.pdf") as source:
        assert len(source) == 1 and not source.is_repaired and source[0].get_images()[0][1] > 0
        expected = {w[4]: fitz.Rect(w[:4]) for w in source[0].get_text("words")}
        source_pixels = rgb(source[0]).copy()
    assert set(expected) == {"SAMPLE", "ID", "AMOUNT", "000123", "000124", "-17.25", "135.60", "ARCHIVE"}
    for file, values in [("ledger", ("-17.25", "135.60")), ("ledger-edited", ("-62.84", "914.07")),
                         ("ledger-cleared", ("", ""))]:
        with fitz.open(folder / (file + ".pdf")) as pdf:
            assert len(pdf) == 1 and not pdf.is_repaired, (file, "print overflow")
            page = pdf[0]
            assert abs(page.rect.width - 595) < 1 and abs(page.rect.height - 842) < 1
            printed = "".join(page.get_text().split())
            pixels = rgb(page)
            for x in (54, 106):
                spot = pixels[115:134, 2*x-8:2*x+8].mean(axis=(0, 1))
                reference = source_pixels[115:134, 2*x-8:2*x+8].mean(axis=(0, 1))
                assert np.max(abs(spot - reference)) < 28, (file, "logo moved or changed", x)
            for word, box in expected.items():
                if word in ("-17.25", "135.60"):
                    value = values[0 if word == "-17.25" else 1]
                    if value != word:
                        assert word not in printed, (file, "old amount still present")
                    if not value:
                        # A bitmap of the old digits remains invisible to text extraction.
                        area = (box + (-6, -1, 6, 1)) * fitz.Matrix(2, 2)
                        x0, y0, x1, y1 = tuple(area.irect)
                        assert pixels[y0:y1, x0:x1].min() > 235, (file, "old ink left behind", word)
                        continue
                    word = value
                hits = page.search_for(word)
                assert len(hits) == 1, (file, word, len(hits))
                hit = hits[0]
                assert abs(hit.x0 - box.x0) < 10 and abs(hit.y0 - box.y0) < 10, (file, word, hit, box)
            page.get_pixmap(matrix=fitz.Matrix(2, 2)).save(str(folder / (file + ".png")))
    print("PASS single A4 sheet, embedded alpha, offsets, editable signs, leading zeros, footer and cleared ink")


def bilingual_inputs(proof, profile):
    original = proof / "bilingual.docx"
    ns = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
    with ZipFile(original) as z:
        body = ElementTree.fromstring(z.read("word/document.xml"))
        footer = ElementTree.fromstring(z.read("word/footer1.xml"))
    assert "請求書" in "".join(footer.itertext()) and "請求書" not in "".join(body.itertext())
    for caption, points in (("金额", 8), ("Amount", 8), ("1,250.00", 10)):
        matches = [r for r in body.iter(ns + "r") if "".join(t.text or "" for t in r.iter(ns + "t")).strip() == caption]
        assert len(matches) == 1, (caption, len(matches))
        size = float(matches[0].find(".//" + ns + "sz").get(ns + "val")) / 2
        assert abs(size - points) <= 0.5, (caption, "font size", size)
    doc = Document(original)
    amounts = [run for tab in doc.tables for row in tab.rows for cell in row.cells
               for paragraph in cell.paragraphs for run in paragraph.runs if run.text == "(17.25)"]
    assert len(amounts) == 1
    amounts[0].text = "(36.98)"
    revised = profile / "bilingual-edited.docx"
    doc.save(revised)
    return [original, revised]


def verify_bilingual(folder):
    for file, amount, excluded in [("bilingual", "(17.25)", "(36.98)"), ("bilingual-edited", "(36.98)", "(17.25)")]:
        with fitz.open(folder / (file + ".pdf")) as pdf:
            assert len(pdf) == 1
            page = pdf[0]
            strings = "".join(page.get_text().split())
            for word in ["金额", "1,250.00", "Amount", "00125", amount, "00126", "8.90", "請求書"]:
                assert strings.count(word) == 1, (file, word)
            assert excluded not in strings
            chinese, = page.search_for("金额")
            english, = page.search_for("Amount")
            value, = page.search_for("1,250.00")
            midpoint = lambda box: (box.y0 + box.y1) / 2
            assert abs(chinese.x0 - english.x0) < 3 and 40 <= chinese.x0 <= 57
            assert 7 < midpoint(english) - midpoint(chinese) < 16
            assert midpoint(chinese) < midpoint(value) < midpoint(english)
            assert 485 < value.x0 < 513 and page.search_for("請求書")[0].y0 > 800
            pix = rgb(page)
            bg = pix[80:123, 550:970].astype(int)
            assert (bg[:, :, 2] - bg[:, :, 0] > 40).mean() > 0.98, "Missing header background"
            title = pix[78:142, 94:284]
            assert (title.min(axis=2) > 210).sum() > 150, "White header text is invisible"
            assert pix[1612:1674, 76:184].min() < 90, "Missing footer ink"
            page.get_pixmap(matrix=fitz.Matrix(2, 2)).save(str(folder / (file + ".png")))
    print("PASS bilingual caption font sizes, alignment, white title, Japanese footer and editable amount")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("proof", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    proof, folder = args.proof.resolve(), args.out.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        profile = Path(tmp)
        doc = Document(proof / "mixed.docx")
        cells = [c for t in doc.tables for row in t.rows for c in row.cells]
        assert [c.text for c in cells] == ["Item", "Total", "A001", "17.25"]
        run, = [r for p in cells[-1].paragraphs for r in p.runs if r.text == "17.25"]
        run.text = "91.64"
        revised = profile / "revised.docx"
        doc.save(revised)
        assert [c.text for t in Document(revised).tables for row in t.rows for c in row.cells] == [
            "Item", "Total", "A001", "91.64"]
        files = [proof / (n + ".docx") for n in ("mixed", "crop-image", "logo-curves-no-text")]
        files.extend(ledger_inputs(proof, profile))
        files.extend(bilingual_inputs(proof, profile))
        assert all(p.is_file() for p in files)
        subprocess.run(["soffice", "-env:UserInstallation=" + (profile / "lo").as_uri(),
                        "--headless", "--convert-to", "pdf", "--outdir", folder, *files, revised],
                       check=True, timeout=100)
        verify_mixed(folder, "mixed", "17.25")
        verify_mixed(folder, "revised", "91.64")
        verify_artwork(folder, proof)
        verify_ledger(folder, proof)
        verify_bilingual(folder)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O")
    main()
