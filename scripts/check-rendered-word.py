"""Print and re-edit only the synthetic simulator DOCX fixtures using LibreOffice."""
import argparse
import subprocess
import tempfile
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile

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
        assert all(p.is_file() for p in files)
        subprocess.run(["soffice", "-env:UserInstallation=" + (profile / "lo").as_uri(),
                        "--headless", "--convert-to", "pdf", "--outdir", folder, *files, revised],
                       check=True, timeout=100)
        verify_mixed(folder, "mixed", "17.25")
        verify_mixed(folder, "revised", "91.64")
        verify_artwork(folder, proof)


if __name__ == "__main__":
    if not __debug__:
        raise SystemExit("Run without -O")
    main()
