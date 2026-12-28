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
from PIL import Image, ImageFilter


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


CLIPPED_VALUES = ["48.27", "-63.80", "301.54", "915.08", "-24.97", "76.31", "520.46", "609.13"]
CLIPPED_EDITS = ["93.62", "-72.19", "102.93", "317.29", "-35.16", "23.46", "281.75", "460.32"]


def clipped_ledger_inputs(proof, profile):
    source = proof / "clipped-ledger.docx"
    with ZipFile(source) as archive:
        fonts = ElementTree.fromstring(archive.read("word/fontTable.xml"))
        w = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
        alternatives = {f.get(w + "name"): f.find(w + "altName").get(w + "val")
                        for f in fonts.findall(w + "font")}
        assert alternatives == {"Helvetica Neue": "Arial", "PingFang SC": "Microsoft YaHei"}
        assert not any(name.startswith("word/fonts/") for name in archive.namelist())
        images = {name: archive.read(name) for name in archive.namelist() if name.startswith("word/media/")}
        assert images
    document = Document(source)
    table, = document.tables
    rows = [[c.text for c in row.cells] for row in table.rows]
    assert rows == [["ID", "AMOUNT"]] + [[f"{201+i:06d}", v] for i, v in enumerate(CLIPPED_VALUES)]
    for row, value in zip(table.rows[1:], CLIPPED_EDITS):
        runs = [run for paragraph in row.cells[1].paragraphs for run in paragraph.runs if run.text]
        assert len(runs) == 1, "Keep the minus sign, decimal and amount together"
        runs[0].text = value
    edited = profile / "clipped-ledger-edited.docx"
    document.save(edited)
    assert [row.cells[1].text for row in Document(edited).tables[0].rows[1:]] == CLIPPED_EDITS
    with ZipFile(edited) as archive:
        assert all(archive.read(name) == data for name, data in images.items())
    for row in table.rows[1:]:
        for paragraph in row.cells[1].paragraphs:
            for run in paragraph.runs:
                run.clear()
    cleared = profile / "clipped-ledger-cleared.docx"
    document.save(cleared)
    assert all(not row.cells[1].text for row in Document(cleared).tables[0].rows[1:])
    return [source, edited, cleared]


def verify_clipped_ledger(folder, proof):
    with fitz.open(proof / "clipped-ledger.pdf") as original:
        page = original[0]
        assert len(original) == 1 and not original.is_repaired
        reference = rgb(page)
        positions = [page.search_for(value)[0] for value in CLIPPED_VALUES]
    for suffix, values in [("", CLIPPED_VALUES), ("-edited", CLIPPED_EDITS), ("-cleared", [""] * 8)]:
        name = "clipped-ledger" + suffix
        with fitz.open(folder / (name + ".pdf")) as doc:
            assert len(doc) == 1 and not doc.is_repaired
            page = doc[0]
            assert abs(page.rect.width - 595.28) < 1 and abs(page.rect.height - 841.89) < 1
            pixels = rgb(page)
            text = "".join(page.get_text().split())
            for token in ["中", "SAMPLE", "ARCHIVE", "000201", "000208"]:
                assert text.count(token) == 1, (name, token)
            for x in (54, 106):
                roi = np.s_[115:134, 2*x-8:2*x+8]
                assert np.max(abs(pixels[roi].mean((0, 1)) - reference[roi].mean((0, 1)))) < 30, "Logo"
            # The comparison stream contains this red rectangle. The original does not.
            assert pixels[1148:1190, 780:970].min() > 235, "Clipped drawing reappeared"
            for i, (box, value) in enumerate(zip(positions, values)):
                row = fitz.Rect(300, box.y0 - 6, 580, box.y1 + 6)
                cells = "".join(page.get_text(clip=row).split())
                assert cells == value, (name, i, cells)
                assert text.count(CLIPPED_VALUES[i]) == int(not suffix), (name, i)
                assert text.count(CLIPPED_EDITS[i]) == int(suffix == "-edited"), (name, i)
                if not value:
                    x0, y0, x1, y1 = (row * fitz.Matrix(2, 2)).irect
                    assert pixels[y0:y1, x0:x1].min() > 235, (name, i, "residual ink")
    print("PASS fractional A4, clipped decoration, CID glyph, logo, eight edited and eight cleared amounts")


def verify_unmapped_ledger(folder, proof, *, negative=False):
    """Refuse a rewritten value, a lost minus, or a full-page image."""
    name = "unmapped-negative" if negative else "unmapped-ledger"
    index = 1 if negative else 0
    expected = CLIPPED_VALUES[index]
    original_text = "-\ue0003.80" if negative else "48\ue00027"
    unsafe = {"-", "3.80", "-3.80"} if negative else {"48", "27", "4827"}
    offset = 38 * index
    with fitz.open(proof / (name + ".pdf")) as source:
        original = source[0]
        assert original_text in original.get_text()
        reference = rgb(original)
        chars = [c for b in original.get_text("rawdict", flags=0)["blocks"]
                 for line in b.get("lines", []) for span in line["spans"] for c in span["chars"]
                 if c["origin"][0] >= 390 and 190 + offset < c["origin"][1] < 205 + offset]
        assert "".join(c["c"] for c in chars) == original_text
    with ZipFile(proof / (name + ".docx")) as z:
        doc = ElementTree.fromstring(z.read("word/document.xml"))
        runs = [t.text for t in doc.iter("{http://schemas.openxmlformats.org/wordprocessingml/2006/main}t") if t.text]
        assert not set(runs).intersection(unsafe | {original_text})
        assert "4827" not in "".join(runs)
        assert all(runs.count(v) == 1 for v in CLIPPED_VALUES if v != expected), "Other amounts must remain editable"
    tables = Document(proof / (name + ".docx")).tables
    rows = [[c.text for c in row.cells] for table in tables for row in table.rows]
    for i, value in enumerate(CLIPPED_VALUES):
        if i != index:
            assert rows.count([f"{201 + i:06d}", value]) == 1, (name, i, "lost or shifted row")
    with fitz.open(folder / (name + ".pdf")) as printed:
        assert len(printed) == 1 and not printed.is_repaired
        page = printed[0]
        pixels = rgb(page)
        cell = "".join(page.get_text(clip=fitz.Rect(300, 174 + offset, 570, 211 + offset)).split())
        assert cell in ("", expected), ("partial or rewritten value", cell)
        assert runs.count(expected) == int(bool(cell))
        for i, value in enumerate(CLIPPED_VALUES):
            if i == index:
                continue
            row = fitz.Rect(300, 174 + i * 38, 570, 211 + i * 38)
            assert "".join(page.get_text(clip=row).split()) == value
        if not cell:
            # Check each glyph separately. A whole-row similarity score can
            # easily miss the handful of pixels occupied by the period.
            for c in chars:
                box = fitz.Rect(c["bbox"]) * fitz.Matrix(2, 2)
                x0, y0, x1, y1 = box.irect
                roi = np.s_[y0:y1, x0:x1]
                ink = (reference[roi].mean(2) < 160)
                assert ink.any()
                visible = pixels[roi].mean(2) < 180
                nearby = np.asarray(Image.fromarray(visible.astype(np.uint8)).filter(ImageFilter.MaxFilter(5)))
                assert nearby[ink].mean() >= 0.80, ("lost glyph", c["c"])
                assert 0.4 < visible.sum() / ink.sum() < 2.2, ("changed ink", c["c"])
    label = "negative leading digit" if negative else "decimal"
    print(f"PASS unmapped {label} retains printed value and seven independent editable amounts")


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


def band_inputs(proof, profile):
    source = proof / "bands.docx"
    doc = Document(source)
    table, = doc.tables
    assert [[c.text for c in r.cells] for r in table.rows] == [
        ["A101", "12.50"], ["A102", "34.75"], ["ITEM", "TOTAL"],
        ["B201", "56.25"], ["B202", "78.90"]]
    # Preserve run formatting while clearing both labels. Any white ink
    # remaining on the blue band would be an old glyph baked into a picture.
    for cell in table.rows[2].cells:
        for p in cell.paragraphs:
            for run in p.runs:
                run.text = ""
    for p in doc.sections[0].footer.paragraphs:
        for run in p.runs:
            run.text = ""
    cleared = profile / "bands-cleared.docx"
    doc.save(cleared)
    return [source, cleared]


def verify_bands(folder, proof):
    for name, path in [("source", proof / "bands.pdf"), ("print", folder / "bands.pdf"),
                       ("cleared", folder / "bands-cleared.pdf")]:
        with fitz.open(path) as pdf:
            assert len(pdf) == 1
            page = pdf[0]
            assert abs(page.rect.width - 595) < 1 and abs(page.rect.height - 842) < 1
            text = "".join(page.get_text().split())
            for label in ("ITEM", "TOTAL", "FORM08"):
                assert text.count(label) == (name != "cleared"), (name, label)
            for label in ("A101", "12.50", "A102", "34.75", "B201", "56.25", "B202", "78.90"):
                assert text.count(label) == 1, (name, label)
            pix = rgb(page)

            def area(x1, y1, x2, y2):
                return pix[2*y1:2*y2, 2*x1:2*x2]

            # Compare actual printed pixels in page coordinates. Keep 2 pt
            # clear of antialiased edges and avoid any glyphs in these strips.
            for box in [(50, 162, 545, 164), (50, 188, 545, 190), (170, 162, 390, 190)]:
                stripe = area(*box).astype(int)
                assert np.max(abs(stripe - [0, 51, 102])) < 15, (name, "interrupted band", box)
            for box in [(1, 160, 46, 204), (549, 160, 594, 204), (1, 194, 594, 206),
                        (1, 811, 45, 837), (550, 811, 594, 837)]:
                assert area(*box).min() > 245, (name, "fill in margin", box)
            assert area(200, 813, 536, 834).max() < 15, (name, "missing black footer")
            for box in [(56, 162, 161, 190), (392, 162, 514, 190), (56, 812, 165, 836)]:
                white = (area(*box).min(axis=2) > 212).sum()
                assert (white == 0 if name == "cleared" else white > 120), (name, "white type", box, white)
            if name != "source":
                page.get_pixmap(matrix=fitz.Matrix(2, 2)).save(str(path.with_suffix(".png")))
    print("PASS inset table band, white margins, editable white captions and footer without residual ink")


# The rows with drawn signs have no editable amount. The left column
# alongside the last bitmap minus remains a separately editable quantity.
SIGN_ART = [(140, 278.5, "17.25"), (200, 278.5, "38.64"), (380, 282, "3"),
            (440, 277.8, "49.81"), (500, 276.5, "57.06"), (560, 278.5, "62.94"),
            (620, 294, "31.48"), (680, 278.5, "54.39")]


def sign_rows(edited):
    return {140: "Vector", 200: "Bitmap", 260: "PositiveUSD" + ("58.21" if edited else "21.75"),
            320: "NegativeUSD" + ("-72.35" if edited else "-43.62"), 380: "Single", 440: "Currency",
            500: "Dollar", 560: "Faded", 620: "Columns" + ("46" if edited else "12"),
            680: "DrawnPlus", 740: "ExplicitUSD" + ("+85.02" if edited else "+76.10"),
            788: "Plain7" + ("8,765.43" if edited else "1,234.56")}


def sign_inputs(proof, profile):
    original = proof / "signs.docx"
    doc = Document(original)
    # A merged cell is returned once per grid column by row.cells. Edit
    # exactly one actual text node, including amounts outside tables.
    nodes = doc._element.xpath(".//w:t")
    for amount, replacement in [("21.75", "58.21"), ("-43.62", "-72.35"), ("+76.10", "+85.02"),
                                ("1,234.56", "8,765.43"), ("12", "46")]:
        node, = [node for node in nodes if amount in (node.text or "")]
        node.text = node.text.replace(amount, replacement)
    edited = profile / "signs-edited.docx"
    doc.save(edited)
    for path in (original, edited):
        reopened = Document(path)
        native = "".join(t.text or "" for t in reopened._element.xpath(".//w:t"))
        assert "".join(native.split()) == "".join(sign_rows(path == edited).values()), (path.name, native)
    return [original, edited]


def sign_pixels(page, rect):
    pix = page.get_pixmap(matrix=fitz.Matrix(4, 4), colorspace=fitz.csGRAY, clip=rect, alpha=False)
    return np.frombuffer(pix.samples, np.uint8).reshape(pix.height, pix.width)


def sign_reference(page):
    # Obtain each glyph's box from the original PDF, including the decimal
    # point. An overall ink count can pass even after losing a leading 1.
    glyphs = [c for b in page.get_text("rawdict")["blocks"] for line in b.get("lines", [])
              for span in line["spans"] for c in span["chars"] if not c["c"].isspace()]
    for y, x, expected in SIGN_ART:
        digits = [c for c in glyphs if abs(c["origin"][1] - y) < 1 and c["origin"][0] > x + 4]
        assert "".join(c["c"] for c in digits) == expected, (y, digits)
        for c in digits:
            left, _, right, _ = c["bbox"]
            rect = fitz.Rect(left, y - 16, right, y + 1)
            ink = sign_pixels(page, rect) < 150
            assert ink.any(), (y, c)
            yield rect, ink


def verify_signs(folder, proof):
    with fitz.open(proof / "signs.pdf") as source:
        reference = list(sign_reference(source[0]))
    for filename in [proof / "signs.pdf", folder / "signs.pdf", folder / "signs-edited.pdf"]:
        with fitz.open(filename) as doc:
            assert len(doc) == 1 and abs(doc[0].rect.height - 842) < 1
            page = doc[0]
            words = "".join(page.get_text().split())
            assert all(word in words for word in ["Vector", "Bitmap", "Positive", "Negative"])
            native = ("58.21", "-72.35") if "edited" in filename.stem else ("21.75", "-43.62")
            assert all(word in words for word in native)
            if filename.parent == folder:
                assert "17.25" not in words and "38.64" not in words
                spans = [s for b in page.get_text("dict")["blocks"] for line in b.get("lines", [])
                         for s in line["spans"]]
                for y, expected in sign_rows("edited" in filename.stem).items():
                    row = [s for s in spans if abs(s["origin"][1] - y) < 4]
                    actual = "".join(s["text"] for s in sorted(row, key=lambda s: s["origin"][0]))
                    assert "".join(actual.split()) == expected, (filename.name, y, actual, expected)
                for rect, ink in reference:
                    printed = sign_pixels(page, rect) < 150
                    # Allow one point of rasterization/print displacement.
                    nearby = Image.fromarray(printed.astype(np.uint8)).filter(ImageFilter.MaxFilter(9))
                    assert printed.sum() >= ink.sum() * .5, (filename.name, rect, "missing glyph")
                    assert np.asarray(nearby)[ink].mean() >= .75, (filename.name, rect, "displaced glyph")
            for y, x, _ in SIGN_ART:
                # Check both axes. A plus must not print as a minus, and
                # the pale stroke must still be visible against the paper.
                mark = sign_pixels(page, fitz.Rect(x, y - 10, x + 7, y - 1))
                mask = mark < (210 if y == 560 else 110)
                assert (mask.sum(axis=1) >= 18).sum() >= 3, (filename.name, y, "horizontal")
                stem = mask[:, 8:20].sum(axis=0)
                assert ((stem >= 18).sum() >= 3) == (y == 680), (filename.name, y, "vertical")
            for y in (140, 200):
                # Inspect only the two narrow spaces between USD and the
                # digits. Adjacent letters must not stand in for a lost sign.
                probe = page.get_pixmap(matrix=fitz.Matrix(4, 4), colorspace=fitz.csGRAY,
                                        clip=fitz.Rect(278.5, y - 8, 285.5, y - 4), alpha=False)
                dark = np.frombuffer(probe.samples, np.uint8).reshape(probe.height, probe.width) < 110
                assert dark.sum(axis=1).max() >= 20 and (dark.sum(axis=1) >= 18).sum() >= 3, (filename.name, y)
                # Digits on the same row must remain present as well.
                unit = page.get_pixmap(matrix=fitz.Matrix(3, 3), colorspace=fitz.csGRAY,
                                       clip=fitz.Rect(287, y - 16, 335, y + 1), alpha=False)
                assert (np.frombuffer(unit.samples, np.uint8) < 110).sum() > 430
    print("PASS graphic minus signs on both amounts and editable signed controls after reprinting")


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
        files.extend(clipped_ledger_inputs(proof, profile))
        files.append(proof / "unmapped-ledger.docx")
        files.append(proof / "unmapped-negative.docx")
        files.extend(bilingual_inputs(proof, profile))
        files.extend(band_inputs(proof, profile))
        files.extend(sign_inputs(proof, profile))
        assert all(p.is_file() for p in files)
        subprocess.run(["soffice", "-env:UserInstallation=" + (profile / "lo").as_uri(),
                        "--headless", "--convert-to", "pdf", "--outdir", folder, *files, revised],
                       check=True, timeout=100)
        verify_mixed(folder, "mixed", "17.25")
        verify_mixed(folder, "revised", "91.64")
        verify_artwork(folder, proof)
        verify_ledger(folder, proof)
        verify_clipped_ledger(folder, proof)
        verify_unmapped_ledger(folder, proof)
        verify_unmapped_ledger(folder, proof, negative=True)
        verify_bilingual(folder)
        verify_bands(folder, proof)
        verify_signs(folder, proof)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O")
    main()
