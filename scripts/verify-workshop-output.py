"""Independent checks of synthetic files from the workshop-results/screens/proof artifact.
Run locally with Python 3, PyMuPDF, numpy, Pillow, openpyxl, python-docx, and tesseract (eng).
This script does not run in the app. Supply only test outputs, never personal documents.
"""
from pathlib import Path
from zipfile import ZipFile
from xml.etree import ElementTree
from io import BytesIO
import csv
import posixpath
import re
import subprocess
import sys
import tempfile
import shutil

from docx import Document
import fitz
import numpy as np
import openpyxl
from PIL import Image, ImageFilter

if not __debug__:
    raise SystemExit("Use Python without -O to run the checks.")
# xcresulttool may insert a counter and UUID before the file extension.
# Normalize only the synthetic filenames in an isolated temporary directory.
_workspace = tempfile.TemporaryDirectory()
root = Path(_workspace.name)
for source in Path(sys.argv[1]).iterdir():
    if source.is_file() and not source.is_symlink():
        name = re.sub(r"_\d+_[0-9a-fA-F-]{36}(?=\.)", "", source.name)
        assert not (root/name).exists(), "duplicate test output"
        shutil.copyfile(source, root/name)
cases = []


def check(f):
    cases.append(f)
    return f


def raster(doc, n=0, scale=1):
    img = doc[n].get_pixmap(matrix=fitz.Matrix(scale, scale), alpha=False)
    return np.frombuffer(img.samples, dtype=np.uint8).reshape(img.height, img.width, 3)


def image(name, mode="RGB"):
    with Image.open(root/name) as img:
        img.load()
        return np.asarray(img.convert(mode))


def pdf(name, count):
    doc = fitz.open(root/name)
    assert len(doc) == count and not doc.needs_pass and not doc.is_repaired, name
    return doc


def label(rgb):
    # Original cards have two red or blue bands covering ~15% of a full A4 page.
    red = ((rgb[:, :, 0] > 190) & (rgb[:, :, 2] < 75)).mean()
    blue = ((rgb[:, :, 2] > 190) & (rgb[:, :, 0] < 75)).mean()
    assert max(red, blue) > .09 and min(red, blue) < .01, (red, blue)
    return "A" if red > blue else "B"


def text(arr):
    stream = BytesIO()
    Image.fromarray(arr).save(stream, format="PNG")
    s = subprocess.run(["tesseract", "stdin", "stdout", "-l", "eng", "--psm", "6"],
                       input=stream.getvalue(), check=True, capture_output=True).stdout
    return re.sub(r"\s+", "", s.decode().upper())


@check
def corrected_document():
    def bands(arr):
        h, w = arr.shape[:2]
        red = (arr[:, :, 0] > 185) & (arr[:, :, 2] < 95)
        blue = (arr[:, :, 2] > 185) & (arr[:, :, 0] < 95)
        centers = []
        for mask in (red, blue):
            left = np.where(mask[:, int(w*.25):int(w*.33)])[0]
            right = np.where(mask[:, int(w*.67):int(w*.75)])[0]
            assert min(left.size, right.size) > 200, "Missing coloured paper marker"
            centers.append((left.mean()/h, right.mean()/h))
        return centers

    original = image("perspective-source.png")
    assert min(b-a for a, b in bands(original)) > .014, "Input lacks a measurable tilt"
    with pdf("perspective.pdf", 1) as doc:
        for arr in (image("perspective-output.png"), raster(doc)):
            h, w = arr.shape[:2]
            upper, lower = bands(arr)
            assert max(upper) < 0.27 < 0.71 < min(lower), (upper, lower)
            assert max(abs(b-a) for a, b in [upper, lower]) < 0.012, "Bands still tilted"
            edge = int(min(h, w)*0.035)
            assert arr[edge:-edge, edge:edge*2].mean() > 225, "Untrimmed outer background"
            assert "SCAN" in text(arr[int(h*.3):int(h*.7)]), "Missing or inverted original text"


@check
def tiff_pages_and_ocr():
    for name in ("tiff-quick.pdf", "tiff-arranged.pdf"):
        with pdf(name, 2) as doc:
            assert [label(raster(doc, i)) for i in (0, 1)] == ["A", "B"], name
    letters = re.sub("[^A-Z]", "", (root/"tiff-ocr.txt").read_text(encoding="utf-8").upper())
    assert letters == "ALPHABRAVO", "Missing, unexpected or reordered TIFF text"


@check
def page_order_and_conversions():
    ordered = pdf("ordered.pdf", 2)
    assert [label(raster(ordered, i)) for i in range(2)] == ["B", "A"]
    for i, expected in enumerate(("B", "A"), 1):
        for kind in ["jpg", "png"]:
            name = f"{kind}-{i}.{kind}"
            with Image.open(root/name) as f:
                assert f.format == ("JPEG" if kind == "jpg" else "PNG")
            assert label(image(name)) == expected
    long = image("long-1.png")
    assert long.shape[1] == 1200 and 3390 < len(long) < 3400
    assert [label(a) for a in np.split(long, 2)] == ["B", "A"]
    for p in pdf("crop-1.pdf", 2):
        for a, b in [(p.cropbox.width, p.mediabox.width), (p.cropbox.height, p.mediabox.height)]:
            assert abs(a/b - .9) < .002


@check
def split_merge_and_marks():
    doc = pdf("merged-mark.pdf", 2)
    assert [label(raster(doc, i)) for i in range(2)] == ["A", "B"]
    originals = pdf("ordered.pdf", 2)
    for i in range(2):
        marked = pdf(f"marked-{i+1}.pdf", 1)
        assert label(raster(marked)) == ["B", "A"][i]
        for output in [raster(marked), raster(doc, 1-i)]:
            # Above the bands the original A4 sheet is white. Check visible marks.
            assert (output[10:200].mean(2) < 245).sum() > 250
            assert (raster(originals, i)[10:200].mean(2) < 245).sum() == 0


@check
def selection_rotation_and_unicode():
    with pdf("compressed-text.pdf", 105) as full:
        for i, page in enumerate(full, start=1):
            assert page.get_text().replace("⻚", "页").split() == f"第 {i} 页 / PAGE-{i}".split(), i
    selected = pdf("selected.pdf", 3)
    arranged = pdf("reordered.pdf", 3)
    for doc, expected in ((selected, [1, 52, 105]), (arranged, [105, 1, 52])):
        assert [int(re.search("PAGE-([0-9]+)", p.get_text())[1]) for p in doc] == expected
    assert [p.rotation for p in arranged] == [0, 0, 90]
    body = (root/"mixed.txt").read_text()
    assert re.findall(r"PAGE-(\d+)", body) == ["1", "52", "105"]
    # Apple may encode the input glyph as U+2EDA instead of U+9875.
    # Require exact fidelity to an independent PDF decoder first, then also
    # check all tokens allowing only this known glyph substitution.
    assert body.split() == [token for p in selected for token in p.get_text().split()]
    expected = [f"第 {i} 页 / PAGE-{i}" for i in (1,52,105)]
    assert body.replace("⻚", "页").split() == " ".join(expected).split()
    if body.count("页") != 3:
        print("NOTICE source PDF and TXT both contain U+2EDA for the page glyph (literal search may differ)")


@check
def jpeg_compression():
    initial = (root/"baseline.pdf").stat().st_size
    assert initial > 500_000
    for name in ["compose.pdf", "compressed.pdf"]:
        size = (root/name).stat().st_size
        assert 0 < size <= 500_000, size
        a = raster(pdf(name, 1), scale=1.5)
        assert "DOCUMENT000123" in text(a[int(.4*len(a)):int(.6*len(a))])
        print(name, initial, "->", size, "bytes")


@check
def signature_and_filters():
    ink = image("ink.png", "RGBA")[:, :, 3]
    assert (ink < 10).mean() > .85 and .01 < (ink > 180).mean() < .08, "lost ink or background"
    clean = image("clean.png", "L")
    original = image("original.png", "L")
    enhanced = image("enhance.png", "L")
    mono = image("mono.png", "L")
    assert np.abs(enhanced.astype(float)-original).mean() > 1
    assert ((mono < 5) | (mono > 250)).mean() > .99 and mono.min() < 5 and mono.max() > 250
    assert clean[:40].mean() > original[:40].mean()+15 and (clean < 90).mean() > .01
    unsigned = pdf("unsigned.pdf", 2)
    signed = pdf("signed.pdf", 2)
    for i in range(2):
        a, b = raster(unsigned, i, 2), raster(signed, i, 2)
        assert label(a) == label(b)
        # Ink crosses the lower band. Exclude that band's existing colors by
        # comparing new black pixels to the same area in the original.
        delta = (b.max(2) < 75) & (a.max(2) > 175)
        region = np.s_[int(.69*len(b)):int(.78*len(b)), int(.35*b.shape[1]):int(.65*b.shape[1])]
        assert delta[region].sum() > 120 if i else delta[region].sum() == 0
        delta[region] = False
        assert delta.sum() < 24, "unexpected dark marks"


@check
def cards_and_watermarks():
    clean = pdf("clean-card.pdf", 1)
    marked = pdf("card.pdf", 1)
    box = marked[0].rect
    assert abs(box.width-595.28) < .1 and abs(box.height-841.89) < .1
    for a, b in [(raster(clean, scale=3), raster(marked, scale=3)), (image("clean-card.png"), image("card.png"))]:
        changed = np.max(abs(a.astype(np.int16)-b), axis=2) > 10
        for channel, opposite in [(0, 2), (2, 0)]:
            y, x = np.where((a[:, :, channel] > 190) & (a[:, :, opposite] < 75))
            width, height = [(np.ptp(v)+1) / 3 * 25.4/72 for v in [x, y]]
            assert abs(width-85.60) < .45 and abs(height-53.98) < .45, (width, height)
            if channel == 0:
                end = y.max()
            else:
                assert y.min() > end
            box = np.s_[y.min()-2:y.max()+3, x.min()-2:x.max()+3]
            assert changed[box].sum() > 500
            changed[box] = False
        assert not changed.any(), "mark outside cards"


@check
def ocr_and_text_layer():
    body = (root/"batch.txt").read_text().upper()
    assert body.index("ALPHA") < body.index("BRAVO")
    doc = pdf("searchable.pdf", 2)
    for i, expected in enumerate(["ALPHA", "BRAVO"]):
        assert doc[i].search_for(expected), (i, expected)
        assert label(raster(doc, i)) == expected[0]


@check
def recognition_spreadsheet_and_csv():
    def rows(name):
        with (root/name).open(encoding="utf-8-sig", newline="") as s:
            return list(csv.reader(s))
    source = [["Item", "Count", "Price"], ["Coffee", "12", "36.50"], ["Tea", "25", "44.00"], ["Milk", "18", "20.50"]]
    for i in (1, 2):
        assert rows(f"raw-{i}.csv") == source, rows(f"raw-{i}.csv")
    assert rows("review-entry.csv") == [source[0], ["Coffee99", "12", "36.50"], *source[2:]]
    expected = source + [["手动核对 0001", "12", "36.50"]] + source[2:]
    assert rows("reviewed.csv") == expected
    wb = openpyxl.load_workbook(root/"reviewed.xlsx")
    sheet = wb.active
    assert sheet.sheet_properties.pageSetUpPr.fitToPage
    assert int(sheet.page_setup.paperSize) == 9 and sheet.page_setup.orientation == "portrait"
    assert sheet.max_row == 7 and sheet.max_column == 3
    for n, row in enumerate(sheet.values):
        assert row[0] == expected[n][0]
        if n:
            assert list(map(float, row[1:])) == list(map(float, expected[n][1:]))
    sheet["A2"] = "updated"
    stream = BytesIO()
    wb.save(stream)
    assert openpyxl.load_workbook(stream).active["A2"].value == "updated"

    narrow, wide = openpyxl.load_workbook(root/"print-layout.xlsx").worksheets
    assert narrow["B1"].value == "00031" and wide["A2"].value == "000023"
    for tab, orientation in [(narrow, "portrait"), (wide, "landscape")]:
        assert tab.sheet_properties.pageSetUpPr.fitToPage and tab.page_setup.orientation == orientation
        assert int(tab.page_setup.paperSize) == 9 and tab.page_setup.fitToWidth == 1 and tab.page_setup.fitToHeight == 0
    assert wide["E2"].value == -1721.25 and wide["E2"].number_format == "#,##0.00"
    assert wide["E3"].value == 1234.50 and wide["E3"].number_format == '"$"#,##0.00;-"$"#,##0.00'


@check
def zip_and_renamed_copies():
    with ZipFile(root/"photos.zip") as z:
        assert z.testzip() is None and z.namelist() == ["ALPHA.png", "BRAVO.png"]
        for i, name in enumerate(z.namelist(), 1):
            assert z.read(name) == (root/f"copy-{i}.png").read_bytes()


@check
def saved_photos():
    files = sorted(root.glob("album-*.png"))
    assert len(files) == 2, f"{len(files)} exported from simulator album"
    values = [text(image(f.name)) for f in files]
    for term in ("ITBPDFFIRST", "ITBPDFSECOND"):
        assert sum(term in value for value in values) == 1, values


@check
def mask_outside_crop():
    with pdf("mask-input.pdf", 2) as original, pdf("mask-cropped.pdf", 2) as output:
        source, saved = original[1], output[1]
        assert source.mediabox.height == 780 and source.rect.height == 180
        assert "CONFIDENTIAL" not in text(raster(original, 1, 2))
        source.set_cropbox(source.mediabox)
        assert "CONFIDENTIAL" in text(raster(original, 1, 2)), "fixture has no hidden scan"
        assert saved.mediabox.height == saved.rect.height == 180
        saved.set_cropbox(saved.mediabox)
        assert "HEADER" in saved.get_text().upper()
        assert "HEADER" in text(raster(output, 1, 2))
        # Uncrop, read page text and inspect even unreferenced image objects.
        # Merely shrinking the MediaBox would still leave a recoverable image.
        for page in output:
            assert "CONFIDENTIAL" not in page.get_text().upper()
            assert "CONFIDENTIAL" not in text(raster(output, page.number, 2))
        images = []
        for xref in range(1, output.xref_length()):
            if output.xref_get_key(xref, "Subtype")[1] == "/Image":
                pixmap = fitz.Pixmap(output, xref)
                images.append((pixmap.width, pixmap.height))
                assert "CONFIDENTIAL" not in text(np.asarray(Image.open(BytesIO(pixmap.tobytes("png"))).convert("RGB")))
        assert sorted(images) == [(1800, 540), (1800, 2340)], images


@check
def mask_rotations():
    original = Path(__file__).resolve().parents[1]/"DocumentTests/RedactionFixtures/mask-rotations.pdf"
    with fitz.open(original) as source, fitz.open(root/"mask-rotations.pdf") as result:
        assert len(source) == len(result) == 4
        for page, out in zip(source, result):
            assert not out.search_for("MASKME")
            src = raster(source, page.number, 2).copy()
            dst = raster(result, out.number, 2).copy()
            assert src.shape == dst.shape, "Unexpected rotation or page size"
            target, = page.search_for("MASKME")
            rect = (target * page.rotation_matrix * fitz.Matrix(2, 2)).irect
            x, y, r, b = tuple(rect)
            # Every dark glyph pixel, including the first and last letter,
            # must now sit inside a solid black mask. Probe white gaps too.
            original_ink = src[y:b, x:r].max(axis=2) < 90
            ys, xs = np.where(original_ink)
            assert len(xs) > 50
            covered = dst[y+ys.min():y+ys.max()+1, x+xs.min():x+xs.max()+1]
            assert (covered.max(axis=2) < 35).mean() >= 0.998, ("incomplete mask", page.rotation)
            src[y-14:b+14, x-14:r+14] = 255
            dst[y-14:b+14, x-14:r+14] = 255
            # Compare retained ink area on the rest of each page. This also
            # catches a blank export or an entirely black page.
            ink = (src.max(axis=2) < 128)
            kept = (dst.max(axis=2) < 128)
            assert ink.sum() > 50
            # Allow a few pixels of font hinting difference between Quartz
            # and MuPDF, but require similar density and location both ways.
            def nearby(mask):
                bitmap = Image.fromarray(mask.astype(np.uint8))
                return np.asarray(bitmap.filter(ImageFilter.MaxFilter(7))) > 0
            assert .65 * ink.sum() < kept.sum() < 1.35 * ink.sum(), ("retained ink", page.rotation)
            assert nearby(kept)[ink].mean() >= .98 and nearby(ink)[kept].mean() >= .98, ("retained text", page.rotation)


def upright(rgb, name):
    red, blue = rgb[:, :, 0], rgb[:, :, 2]
    top = (red > 190) & (blue < 70)
    bottom = (blue > 190) & (red < 70)
    assert top.mean() > .025 and bottom.mean() > .025, name
    assert np.where(top)[0].mean() < np.where(bottom)[0].mean(), name


@check
def layout_outputs():
    words = ["ALPHA", "BRAVO", "CHARLIE"]
    for variant, pages in {
        "a4": words, "titles": words, "blank": ["ALPHA", "", "BRAVO", "CHARLIE"],
        "odd": ["ALPHA", "CHARLIE"], "even": ["BRAVO"], "two": ["ALPHA BRAVO", "CHARLIE"]
    }.items():
        name = f"print-{variant}.pdf"
        doc = pdf(name, len(pages))
        for i, target in enumerate(pages):
            page = doc[i]
            raw = page.get_text()
            labels = re.findall("ALPHA|BRAVO|CHARLIE", raw)
            assert labels == target.split(), (name, i, labels)
            rgb = raster(doc, i)
            if not target:
                assert not raw.strip() and rgb.min() == 255, name
                continue
            if variant in ("a4", "two"):
                w, h = (842, 595) if variant == "two" else (595, 842)
                assert abs(page.rect.width - w) < 1 and abs(page.rect.height - h) < 1, name
            if variant == "two":
                left, right = np.array_split(rgb, 2, axis=1)
                upright(left, name)
                if i == 0:
                    upright(right, name)
                    assert page.search_for("ALPHA")[0].x1 < page.search_for("BRAVO")[0].x0
                else:
                    assert right.min() == 255, "Unexpected duplicate on last sheet"
            else:
                upright(rgb, name)
            if variant == "titles":
                flat = re.sub(r"\s+", "", raw)
                assert "ITB-HEAD" in flat and f"FOOT{i+1}/3" in flat, flat
                assert page.search_for("ITB-HEAD")[0].y1 < page.search_for(target)[0].y0
                assert page.search_for("FOOT")[0].y0 > page.search_for(target)[0].y1


@check
def grayscale_and_binary():
    for mode in ("gray", "binary"):
        doc = pdf(f"print-{mode}.pdf", 3)
        for i, page in enumerate(doc):
            assert not page.get_text().strip()
            rgb = raster(doc, i)
            assert np.ptp(rgb, axis=2).max() <= 2 and rgb.min() < 60 and rgb.max() > 248, mode
            images = page.get_images(full=True)
            assert len(images) == 1, (mode, i)
            pix = fitz.Pixmap(doc, images[0][0])
            assert pix.n == 1
            shades = np.unique(np.frombuffer(pix.samples, dtype=np.uint8))
            if mode == "binary":
                assert shades.tolist() == [0, 255], shades
            else:
                assert len(shades) > 2


@check
def reused_pdf_selection():
    for mode in ("png", "jpg", "long"):
        ext = "jpg" if mode == "jpg" else "png"
        for i in range(2 if mode == "long" else 3):
            name = f"batch-{mode}-{i}.{ext}"
            with Image.open(root/name) as result:
                assert result.format == ("JPEG" if mode == "jpg" else "PNG")
                rgb = np.asarray(result.convert("RGB"))
            count = 2 if mode == "long" and i == 0 else 1
            h, w = rgb.shape[:2]
            assert abs(h / w - 1.5 * count) < .01, name
            for part in np.array_split(rgb, count, axis=0):
                upright(part, name)
            if mode == "png":
                assert ["ALPHA", "BRAVO", "CHARLIE"][i] in text(rgb[h // 3: 2*h // 3]), name


@check
def stamps_numbers_and_watermarks():
    def ink(rgb, channel):
        v = rgb.astype(np.int16)
        return v[:, :, channel] > np.maximum(v[:, :, 1], v[:, :, 2 - channel]) + 25
    for mode, channel in (("red", 0), ("blue", 2)):
        doc = pdf(f"stamp-{mode}.pdf", 2)
        for i, marker in enumerate(("FIRSTMARK", "SECONDMARK")):
            assert marker in doc[i].get_text()
            pixels = ink(raster(doc, i), channel)
            if mode == "blue" and i == 1:
                assert not pixels.any()
            else:
                assert pixels.sum() > 60
    doc = pdf("numbered.pdf", 3)
    for i, marker in enumerate(("COVERMARK", "SECONDMARK", "THIRDMARK")):
        assert marker in doc[i].get_text()
        page_num = raster(doc, i)[-90:, 210:]
        if i == 0:
            assert page_num.min() == 255
        else:
            assert (page_num < 200).sum() > 40
            assert str(i) in doc[i].get_text()
    for mode in ("tiled", "footer"):
        doc = pdf(f"mark-{mode}.pdf", 2)
        for i, marker in enumerate(("WATERMARKSOURCE", "SECONDPAGE")):
            assert marker in doc[i].get_text()
            pixels = ink(raster(doc, i), 0)
            assert pixels.sum() > 40
            if mode == "footer":
                assert np.where(pixels)[0].min() > pixels.shape[0] * .6
            else:
                assert pixels[:pixels.shape[0] // 2].any() and pixels[pixels.shape[0] // 2:].any()


@check
def privacy_and_difference():
    report = (root/"changed.md").read_text(encoding="utf-8")
    assert "17.25" in report and "18.25" in report
    doc = pdf("no-annotations.pdf", 2)
    assert all(not doc.metadata.get(k) for k in ("author", "title", "keywords", "subject"))
    assert not doc.is_form_pdf
    for i, page in enumerate(doc):
        assert not page.first_annot and not page.first_widget and not page.get_links()
        assert "KEEP-FORM" not in page.get_text() and f"PAGE {i+1}" in page.get_text()


@check
def barcode_contents():
    lines = (root/"barcodes.txt").read_text(encoding="utf-8").split("\n\n")
    assert len(lines) == 4
    assert lines[0].splitlines() == ["[1] label.png", "QR", "ITB-QR-00042"]
    assert lines[1].startswith("[2] pages.pdf · 1\n") and "ITB" not in lines[1]
    assert lines[2].splitlines() == ["[3] pages.pdf · 2", "Code 128", "ITB-128-0017"]
    assert lines[3].splitlines() == ["[4] pages.pdf · 3", "QR", "ITB-QR-00042"]


@check
def word_visibility():
    rebuilt = pdf("visible-only.pdf", 1)
    text_layer = re.sub(r"\s+", "", rebuilt[0].get_text().upper())
    assert "VISIBLE" in text_layer and "SECRET" not in text_layer
    assert "VISIBLE" in text(raster(rebuilt, scale=3))
    for mode in ("hidden", "zero", "nested", "black", "white"):
        name = f"visibility-{mode}.docx"
        Document(root/name)
        with ZipFile(root/name) as doc:
            assert doc.testzip() is None
            xml = b"".join(doc.read(k) for k in doc.namelist() if k.endswith((".xml", ".rels")))
            flat = re.sub(rb"<[^>]+>|\s+", b"", xml)
            assert b"SECRET" not in flat, name
            assert not any(k.lower().endswith(".pdf") for k in doc.namelist()), name
            media = [k for k in doc.namelist() if k.startswith("word/media/")]
            if mode in ("hidden", "zero", "nested"):
                assert media and b"pic:pic" in xml, name
                with Image.open(BytesIO(doc.read(media[0]))) as original:
                    img = original.convert("RGBA")
                    assert img.getchannel("A").getextrema() == (255, 255)
                    white = Image.new("RGBA", img.size, "white")
                    gray = np.asarray(Image.alpha_composite(white, img).convert("L"))
                assert (gray < 128).sum() > 100, name
            else:
                assert b"VISIBLE" in flat or media, name


@check
def word_clip_controls():
    # One Unicode mapping, three different amounts of ink. A rule on the
    # baseline must not authenticate an invisible or partly clipped glyph.
    for case in ("cell", "half", "thin"):
        stem = "clip-" + case
        with pdf(stem + ".pdf", 1) as source:
            assert source[0].get_text().count("中") == 1, case
            assert any(f[2] == "Type0" and f[3] == "ITBFixtureGlyph-Regular"
                       and source.extract_font(f[0])[-1] for f in source[0].get_fonts()), case
            pixels = raster(source, scale=4)
        with ZipFile(root/(stem + ".docx")) as doc:
            assert doc.testzip() is None
            assert not any(n.lower().endswith(".pdf") for n in doc.namelist()), case
            xml = [ElementTree.fromstring(doc.read(n)) for n in doc.namelist() if n.endswith((".xml", ".rels"))]
            content = "".join("".join(part.itertext()) for part in xml)
            if case == "cell":
                assert content.count("中") == 1 and "17.25" in content and "VISIBLE" in content, case
                continue
            assert "中" not in content
            assert not any("中" in v for p in xml for e in p.iter() for v in e.attrib.values())
            media = [n for n in doc.namelist() if n.startswith("word/media/") and not n.endswith("/")]
            assert len(media) == 1, case
            with Image.open(BytesIO(doc.read(media[0]))) as img:
                rgba = img.convert("RGBA")
                assert rgba.getchannel("A").getextrema() == (255, 255), case
                actual = np.asarray(rgba.convert("L").resize((320*4, 180*4), Image.Resampling.LANCZOS))
            # Exclude the horizontal rule at y=117..118 (top-down).
            for x1, x2 in [(31, 45), (46, 57)]:
                roi = np.s_[4*100:4*116, 4*x1:4*x2]
                expected_ink = (pixels[roi][:, :, 0] < 128).sum()
                actual_ink = (actual[roi] < 128).sum()
                if case == "half" and x1 == 31:
                    assert expected_ink > 90 and .65 < actual_ink / expected_ink < 1.35, case
                else:
                    assert expected_ink == 0 and actual_ink < 6, case


@check
def hidden_amount_symbols():
    for case, x0, x1 in [("minus", 24, 32), ("first", 32, 45), ("digit", 45, 59),
                         ("period", 72, 78), ("clip", 72, 78), ("clip-minus", 24, 32), ("form", 24, 32),
                         ("white-minus", 24, 32), ("white-dot", 72, 78)]:
        prefix = "paint" if case.startswith("white-") else "symbol"
        with ZipFile(root/f"{prefix}-{case}.docx") as doc:
            assert doc.testzip() is None
            xml = b"".join(doc.read(k) for k in doc.namelist() if k.endswith((".xml", ".rels")))
            assert b"917.25" not in re.sub(rb"<[^>]+>|\s+", b"", xml), case
            assert not any(k.lower().endswith(".pdf") for k in doc.namelist())
            picture, = [k for k in doc.namelist() if k.startswith("word/media/")]
            with Image.open(BytesIO(doc.read(picture))) as im:
                assert im.size == (960, 480) and im.convert("RGBA").getchannel("A").getextrema() == (255, 255)
                gray = np.asarray(im.convert("L"))
            box = gray[85*3:107*3, (x0+1)*3:(x1-1)*3]
            assert (box.max() < 15 if case == "digit" else box.min() > 240), case
            assert (gray[85*3:107*3, 81*3:106*3] < 80).sum() > 50, "Visible suffix lost"
    with ZipFile(root/"paint-table.docx") as doc:
        assert doc.testzip() is None
        words = re.sub(rb"<[^>]+>|\s+", b"", doc.read("word/document.xml"))
        for token in [b"VISIBLE", b"REPORT", b"17.25"]:
            assert words.count(token) == 1, "Cell shading or border turned visible text into a picture"


@check
def word_output():
    if "--before-mixed" not in sys.argv:
        path = root/"mixed.docx"
        with ZipFile(path) as z:
            assert z.testzip() is None
            pngs = [np.asarray(Image.open(BytesIO(z.read(k))).convert("RGB"))
                    for k in z.namelist() if k.startswith("word/media/") and k.endswith(".png")]
            xml = z.read("word/document.xml")
        assert len(pngs) >= 2
        # Two logos and a banner in this fixture. No placed picture may
        # intersect its four editable cells (the old output retained "17").
        from lxml import etree
        node = etree.fromstring(xml)
        for anchor in node.xpath('//*[local-name()="anchor"][.//*[local-name()="blip"]]'):
            y = int(anchor.xpath('./*[local-name()="positionV"]/*[local-name()="posOffset"]/text()')[0]) / 12700
            height = int(anchor.xpath('./*[local-name()="extent"]/@cy')[0]) / 12700
            # The second, landscape page contains just its full-page graphic.
            if height < 300:
                assert y >= 225 or y + height <= 150, ("bitmap on editable cells", y, height)

        assert any(im.shape[0] < 200 and (im[:, :, 0] > 240).mean() > .9
                   and (im[:, :, 2] < 20).mean() > .9 for im in pngs), "Logo not separate"
        assert (b"wps:wsp" in xml and b'val="0000FF"' in xml) or any((im[:, :, 2] > 230).mean() > .9 and (im[:, :, 0] < 25).mean() > .9
                   and im.shape[0] > 50 for im in pngs), "Blue banner missing"
        doc = Document(path)
        assert len(doc.sections) == 2 and doc.sections[1].page_width > doc.sections[1].page_height
        cells = [cell for t in doc.tables for row in t.rows for cell in row.cells]
        assert any(c.text == "17.25" for c in cells)
        amount = next(c for c in cells if c.text == "17.25")
        sizes = [run.font.size.pt for p in amount.paragraphs for run in p.runs if run.font.size]
        assert sizes and min(sizes) >= 10, sizes
        cell = next(c for c in cells if c.text == "A001")
        cell.text = "B002"
        saved = BytesIO()
        doc.save(saved)
        assert any(c.text == "B002" for t in Document(saved).tables for row in t.rows for c in row.cells)
    for name in ["editable", "layout", "scan", "photos"]:
        path = root/f"{name}.docx"
        with ZipFile(path) as z:
            assert z.testzip() is None
        doc = Document(path)
        if name == "layout":
            assert len(doc.inline_shapes) == 2 and len(doc.sections) == 2
            assert doc.sections[0].page_width < doc.sections[0].page_height
            assert doc.sections[1].page_width > doc.sections[1].page_height
        else:
            paragraphs = "\n".join(p.text for p in doc.paragraphs)
            first, last = ("中英", "請求書") if name == "editable" else ("ALPHA", "BRAVO")
            assert paragraphs.index(first) < paragraphs.index(last)
            if name == "editable":
                assert "000123 <&>" in paragraphs
            doc.paragraphs[0].text = "校对"
            stream = BytesIO()
            doc.save(stream)
            assert Document(stream).paragraphs[0].text == "校对"


@check
def word_bands():
    with ZipFile(root/"bands.docx") as archive:
        assert archive.testzip() is None
    doc = Document(root/"bands.docx")
    table, = doc.tables
    assert len(table.columns) == 2 and len(table.rows) == 5
    assert [cell.text for cell in table.rows[2].cells] == ["ITEM", "TOTAL"]
    assert not table._tbl.xpath(".//w:tcPr/w:shd")
    footer = "".join(p.text for p in doc.sections[0].footer.paragraphs)
    assert "".join(footer.split()) == "FORM08"
    table.cell(2, 1).text = "REVISED"
    modified = BytesIO()
    doc.save(modified)
    reopened = Document(modified)
    assert reopened.tables[0].cell(2, 1).text == "REVISED"
    assert reopened.tables[0].cell(3, 1).text == "56.25"


@check
def compression_keeps_vectors():
    assert (root/"vector-result.pdf").stat().st_size <= (root/"vector-source.pdf").stat().st_size
    for name in ("vector-source.pdf", "vector-result.pdf"):
        with fitz.open(root/name) as doc:
            assert len(doc) == 2 and not doc.is_repaired
            for index, page in enumerate(doc):
                paths = page.get_drawings()
                assert any(abs((p.get("width") or 0) - .25) < .015 and
                           abs(p["rect"].width - 360) < .5 and abs(p["rect"].y0 - 140) < .5
                           for p in paths), (name, index, "0.25 pt line")
                assert any(p.get("fill") and abs(p["rect"].width - 75) < .5 and
                           abs(p["rect"].height - 31) < .5 for p in paths), (name, index, "rectangle")
                rgb = raster(doc, index)
                assert tuple(rgb.shape[:2]) == (560, 420)
                assert rgb[212, 86, 0] > 195 and rgb[212, 86, 1] < 70
                if index:
                    assert rgb[76, 91, 2] > 195 and rgb[76, 91, 0] < 70
                else:
                    assert rgb[76, 91].min() > 240


def ledger_mark(rgb):
    # Check the preview only. The navigation buttons, segmented selector
    # and bottom share button can be blue even when the page is blank.
    h, w = rgb.shape[:2]
    body = rgb[int(.19*h):int(.77*h), int(.02*w):int(.98*w)]
    r, g, b = np.moveaxis(body.astype(np.int16), 2, 0)
    pink = (r > 145) & (r-g > 48) & (r-b > 32)
    blue = (b > 115) & (b-g > 42) & (b-r > 78)
    # The synthetic logo is two adjacent squares, translucent red and
    # opaque blue in that order. Require a contiguous patch in both axes.
    size = max(4, w // 170)
    def patches(mask):
        integral = np.pad(mask, ((1, 0), (1, 0))).cumsum(0, dtype=np.int32).cumsum(1, dtype=np.int32)
        count = integral[size:, size:] + integral[:-size, :-size]
        count -= integral[:-size, size:] + integral[size:, :-size]
        return count * 10 >= size * size * 9
    left, right = patches(pink), patches(blue)
    if not left.any() or not right.any():
        return False
    # Looking right at most one logo width avoids matching isolated icons.
    total = np.pad(right, ((0, 0), (1, 0))).cumsum(1, dtype=np.int32)
    y, x = np.nonzero(left)
    return bool((total[y, np.minimum(x + w // 7, right.shape[1])] >
                 total[y, np.minimum(x + size, right.shape[1])]).any())


@check
def word_preview_graphics():
    missing = []
    for name in ("LedgerSource", "LedgerBeforeSaving", "Ledger"):
        screenshot = image("iToolbox-Workshop-" + name + ".png")
        if not ledger_mark(screenshot):
            missing.append(name)
    assert not missing, "Ledger graphic missing in " + ", ".join(missing)


@check
def word_graphic_signs():
    with ZipFile(root/"signs.docx") as archive:
        assert archive.testzip() is None
        xml = ElementTree.fromstring(archive.read("word/document.xml"))
        text = "".join(xml.itertext())
        assert "21.75" in text and "-43.62" in text
        assert "17.25" not in text and "38.64" not in text
        assert any(name.startswith("word/media/") for name in archive.namelist())
        # Exact native values, including the sign, in reading order. Ignore
        # DrawingML coordinates, which can also contain individual digits.
        native = "".join(t.text or "" for t in xml.findall(".//{*}t"))
        assert "".join(native.split()) == (
            "VectorBitmapPositiveUSD21.75NegativeUSD-43.62SingleCurrencyDollarFaded"
            "Columns12DrawnPlusExplicitUSD+76.10Plain71,234.56"), native

        # Reassemble only the embedded PNGs at their page anchors. A logo,
        # unused media part or positive text layered over a missing sign
        # cannot count as a protected amount.
        links = ElementTree.fromstring(archive.read("word/_rels/document.xml.rels"))
        targets = {link.get("Id"): link.get("Target") for link in links}
        canvas = Image.new("L", (595 * 4, 842 * 4), 255)
        for anchor in xml.findall(".//{*}anchor"):
            blip = anchor.find(".//{*}blip")
            if blip is None:
                continue
            key, = [value for name, value in blip.attrib.items() if name.endswith("}embed")]
            path = targets[key]
            assert path.startswith("media/") and path.endswith(".png")
            x, y = [round(int(v.text) * 4 / 12700) for v in anchor.findall(".//{*}posOffset")]
            extent = anchor.find("{*}extent")
            size = tuple(round(int(extent.get(k)) * 4 / 12700) for k in ("cx", "cy"))
            assert 0 < size[0] <= canvas.width and 0 < size[1] <= canvas.height
            with Image.open(BytesIO(archive.read("word/" + path))) as png:
                tile = png.convert("RGBA").resize(size)
                canvas.paste(tile.convert("L"), (x, y), tile.getchannel("A"))
        art = np.asarray(canvas)
    with pdf("signs.pdf", 1) as source:
        original = source[0].get_text()
        assert "17.25" in original and "38.64" in original
        ink = raster(source, scale=4)[:, :, 0]
        for y, x, amount in [(140, 278.5, "17.25"), (200, 278.5, "38.64"), (380, 282, "3"),
                             (440, 277.8, "49.81"), (500, 276.5, "57.06"), (560, 278.5, "62.94"),
                             (620, 294, "31.48"), (680, 278.5, "54.39")]:
            left = round(4 * x)
            mark = art[4*y-40:4*y-4, left:left+28] < (210 if y == 560 else 110)
            assert (mark.sum(axis=1) >= 18).sum() >= 3, (amount, "horizontal stroke")
            assert ((mark[:, 8:20].sum(axis=0) >= 18).sum() >= 3) == (y == 680), (amount, "vertical stroke")
            # This fixture uses Helvetica at 18 pt. Ask the source PDF for
            # each digit's actual box, including the one-character total.
            glyphs = source[0].get_text("rawdict", clip=fitz.Rect(x + 4, y - 24, 365, y + 9))
            chars = [c for b in glyphs["blocks"] for line in b.get("lines", [])
                     for span in line["spans"] for c in span["chars"] if not c["c"].isspace()]
            assert "".join(c["c"] for c in chars) == amount
            for c in chars:
                x0, _, x1, _ = c["bbox"]
                cell = np.s_[4*y-64:4*y+4, round(x0*4):round(x1*4)]
                assert (art[cell] < 150).sum() >= (ink[cell] < 150).sum() * .5 > 0, (amount, c["c"])


@check
def word_table():
    path = root/"reviewed.docx"
    with ZipFile(path) as z:
        assert z.testzip() is None
    doc = Document(path)
    assert len(doc.tables) == 1 and not doc.inline_shapes
    with (root/"reviewed.csv").open(encoding="utf-8-sig", newline="") as csv_file:
        expected = list(csv.reader(csv_file))
    assert [[cell.text for cell in row.cells] for row in doc.tables[0].rows] == expected
    assert doc.tables[0].cell(4, 0).text == "手动核对 0001"
    doc.tables[0].cell(3, 2).text = "001.75"
    stream = BytesIO()
    doc.save(stream)
    assert Document(stream).tables[0].cell(3, 2).text == "001.75"


@check
def open_every_pdf_page():
    """An intact first page is insufficient for exported and reordered PDFs."""
    files = sorted(root.glob("*.pdf"))
    assert files
    pages = 0
    for path in files:
        with fitz.open(path) as document:
            assert document.is_pdf and not document.needs_pass and not document.is_repaired, path.name
            assert len(document) > 0
            for page in document:
                assert not page.rect.is_empty and not page.rect.is_infinite, path.name
                scale = 128 / max(page.rect.width, page.rect.height)
                bitmap = page.get_pixmap(matrix=fitz.Matrix(scale, scale), alpha=False)
                assert bitmap.width and bitmap.height and bitmap.samples, (path.name, page.number)
                pages += 1
    print("PDFs rendered:", len(files), "pages:", pages)


def check_office_parts(path):
    """Validate the local OOXML links used by these generated files, including drawings."""
    rel = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
    with ZipFile(path) as archive:
        assert archive.testzip() is None, path.name
        parts = set(archive.namelist())
        assert len(parts) == len(archive.namelist()), (path.name, "duplicate part")
        assert {"[Content_Types].xml", "_rels/.rels"} <= parts
        parsed = {name: ElementTree.fromstring(archive.read(name)) for name in parts
                  if name.endswith((".xml", ".rels"))}
        for name, part in parsed.items():
            parent, leaf = posixpath.split(name)
            if name.endswith(".rels"):
                ids = set()
                for item in part:
                    key = item.attrib["Id"]
                    assert key and key not in ids and item.get("TargetMode", "Internal") == "Internal"
                    ids.add(key)
                    target = posixpath.normpath(posixpath.join(posixpath.dirname(parent), item.attrib["Target"]))
                    assert target.lstrip("/") in parts, (path.name, name, target)
            else:
                refs = posixpath.join(parent, "_rels", leaf + ".rels")
                available = {item.attrib["Id"] for item in parsed.get(refs, [])}
                for element in part.iter():
                    for key, value in element.attrib.items():
                        if key.startswith(rel):
                            assert value in available, (path.name, name, value)
        for name in parts:
            if name.lower().endswith((".jpg", ".jpeg", ".png")):
                with Image.open(BytesIO(archive.read(name))) as picture:
                    picture.load()
                    assert picture.width and picture.height


@check
def open_every_office_copy():
    docs = sorted(root.glob("*.docx"))
    books = sorted(root.glob("*.xlsx"))
    assert (docs or "--before-word" in sys.argv) and books
    for path in docs + books:
        check_office_parts(path)
        if path.suffix == ".docx":
            doc = Document(path)
            assert doc.sections and (doc.paragraphs or doc.tables), path.name
        else:
            book = openpyxl.load_workbook(path, read_only=True)
            try:
                assert book.worksheets and all(any(sheet.values) for sheet in book.worksheets)
            finally:
                book.close()
    print("Office packages opened:", len(docs), "DOCX,", len(books), "XLSX")


failed = []
for case in cases:
    if case.__name__ in {"mask_rotations", "mask_outside_crop"} and "--before-redaction" in sys.argv:
        continue
    if case.__name__ == "word_table" and ("--before-table-word" in sys.argv or "--before-word" in sys.argv):
        continue
    if case.__name__ == "word_output" and "--before-word" in sys.argv:
        continue
    try:
        case()
        print("PASS", case.__name__)
    except Exception as e:
        failed.append(case.__name__)
        import traceback
        print("FAIL", case.__name__, type(e).__name__, str(e), traceback.extract_tb(e.__traceback__)[-1].line)
if failed:
    raise SystemExit("Failed: " + ", ".join(failed))
