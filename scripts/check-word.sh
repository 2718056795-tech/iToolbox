#!/bin/bash
# Run with bash scripts/check-word.sh. No simulator, input files or build artifacts.
# Requires swiftc, Python 3, python-docx and Pillow. With soffice, also install
# PyMuPDF and CJK fonts for the headless PDF checks.
set -euo pipefail
cd "$(dirname "$0")/.."
repo="$PWD"
# The Swift 6.3.1 Linux driver can crash when TMPDIR contains non-ASCII bytes.
work=$(mktemp -d /tmp/itoolbox-word.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
export TMPDIR="$work"

cat > "$work/main.swift" <<'SWIFT'
import Foundation

let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
try WordDocument.write(to: folder.appendingPathComponent("editable.docx")) { writer in
    try writer.append(text: "  对账  000123\t<&> \"A\"  \r\n\r\n清\u{0}单\u{B}\u{1F}结束\r   \nA &amp; B")
    try writer.append(text: "請求書 かな / 한글\n12345678901234567890\t-15.30\n12.5% 1.2E-7 =1+1\n")
    try writer.append(text: "尾\u{C}\u{FFFE}\u{FFFF}页 0099")
}

let spans = [ExtractedTable.Cell(rows: 0...1, columns: 0...1, text: "original")]
let table = ExtractedTable(page: 1, number: 1, estimated: false,
    rows: [["核对 & <A>", "", "00125"], ["", "", "-12.05"], ["3.5%", "001\tA", "1.0E-8\nB"]], merged: spans)
var revised = table
revised.rows[1][1] = "kept"
try WordDocument.writeTables([table, revised], to: folder.appendingPathComponent("tables.docx"))

let sizes = try JSONDecoder().decode([CGSize].self, from: Data(CommandLine.arguments[1].utf8))
try WordDocument.write(to: folder.appendingPathComponent("layout.docx")) { writer in
    for (index, size) in sizes.enumerated() {
        let jpeg = try Data(contentsOf: folder.appendingPathComponent("\(index).jpg"))
        try writer.append(jpeg: jpeg, points: size)
    }
}

func fragment(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, size: CGFloat,
              bold: Bool = false, italic: Bool = false, color: UInt32 = 0x10203A) -> WordLine {
    WordLine(text: text, rect: CGRect(x: x, y: y, width: width, height: height),
             fontSize: size, bold: bold, italic: italic, color: color)
}
let mixedPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAJklEQVR4nGM8ISfHgA8w4ZVlYGBgQWL/R5NjJMoEyhUgu4GRLBMA0E8CGQ2G8E8AAAAASUVORK5CYII=")!
try WordDocument.write(to: folder.appendingPathComponent("dense.docx")) { writer in
    var lines = [fragment("Totals", x: 24, y: 40, width: 60, height: 13, size: 11)]
    for (i, text) in ["12.01", "22.02", "32.03", "42.04"].enumerated() {
        lines.append(fragment(text, x: 480, y: CGFloat(810 + 5*i), width: 18, height: 5, size: 5))
    }
    try writer.append(mixed: WordPage(points: CGSize(width: 595, height: 842), lines: lines, graphics: []))
}
try WordDocument.write(to: folder.appendingPathComponent("mixed.docx")) { writer in
    try writer.append(mixed: WordPage(
        points: CGSize(width: 595.276, height: 841.89),
        lines: [
            fragment("金额", x: 40, y: 100, width: 36, height: 10, size: 8, bold: true, color: 0xFFFFFF),
            fragment("1,250.00", x: 500, y: 104, width: 62, height: 12, size: 10, italic: true, color: 0x366092),
            fragment("Amount", x: 40, y: 110, width: 52, height: 10, size: 8),
            fragment("00125", x: 500, y: 140, width: 40, height: 12, size: 10),
            fragment("(17.25)", x: 500, y: 160, width: 50, height: 12, size: 10),
            fragment("First tight line", x: 24, y: 719, width: 120, height: 8, size: 7.2),
            fragment("Second tight line", x: 24, y: 728.5, width: 120, height: 8, size: 7.2),
            fragment("Third tight line", x: 24, y: 738, width: 120, height: 8, size: 7.2),
            fragment("末行说明", x: 24, y: 790, width: 52, height: 12, size: 7.2),
            fragment("請求書", x: 24, y: 812, width: 48, height: 12, size: 7.2)
        ],
        graphics: [
            WordGraphic(png: mixedPNG, rect: CGRect(x: 26.11, y: 22.47, width: 136.59, height: 49.63))
        ],
        shapes: [
            WordShape(rect: CGRect(x: 22.6, y: 76.8, width: 547.4, height: 32.7), fill: 0x366092, stroke: nil, lineWidth: 0),
            WordShape(rect: CGRect(x: 22.1, y: 254.1, width: 547.9, height: 0.28), fill: nil, stroke: 0x8AA0B8, lineWidth: 0.28)
        ]
    ))
}
SWIFT

python3 -B scripts/word_sources.py > "$work/sources.txt"
sources=()
while IFS= read -r file; do sources+=("$file"); done < "$work/sources.txt"
swiftc -j 4 -module-cache-path "$work/modules" "${sources[@]}" "$work/main.swift" -o "$work/export"

cd "$work"
python3 -Bu - <<'PY'
import json
from pathlib import Path
import shutil
import subprocess
from xml.etree import ElementTree
from zipfile import ZipFile

from docx import Document
from docx.enum.section import WD_ORIENT
from docx.oxml.ns import qn
from PIL import Image

if not __debug__:
    raise SystemExit("Run Python without -O so assertions are enabled.")

sizes = [(612, 792), (842, 595), (720, 405), (420, 595)]
colors = [(195, 40, 35), (25, 145, 65), (40, 70, 215), (215, 140, 20)]
for i, size in enumerate(sizes):
    Image.new("RGB", size, colors[i]).save(f"{i}.jpg")
subprocess.run(["./export", json.dumps(sizes)], check=True)

pages = [
    ['  对账  000123\t<&> "A"  ', "", "清单结束", "   ", "A &amp; B"],
    ["請求書 かな / 한글", "12345678901234567890\t-15.30", "12.5% 1.2E-7 =1+1", ""],
    ["尾页 0099"],
]


def reopen(name, pictures):
    with ZipFile(name) as archive:
        assert archive.testzip() is None, name
        names = archive.namelist()
        assert len(names) == len(set(names)), (name, "duplicate ZIP members")
        media = [n for n in names if n.startswith("word/media/")]
        xml = ElementTree.fromstring(archive.read("word/document.xml"))
        blips = list(xml.iter(qn("a:blip")))
        assert len(media) == len(blips) == pictures, (name, media, len(blips))
    doc = Document(name)
    assert len(doc.inline_shapes) == pictures, name
    for i, blip in enumerate(blips):
        part = doc.part.related_parts[blip.attrib[qn("r:embed")]]
        assert part.content_type == "image/jpeg", (name, i + 1)
        assert part.blob == Path(f"{i}.jpg").read_bytes(), (name, i + 1, "wrong image")
    return doc


def editable(name, expected):
    doc = reopen(name, 0)
    assert len(doc.sections) == 1, name
    actual = [[]]
    for p in doc.paragraphs:
        if p.paragraph_format.page_break_before:
            actual.append([])
        actual[-1].append(p.text)
    assert actual == expected, (name, actual)
    return doc


def layout(name):
    doc = reopen(name, len(sizes))
    assert len(doc.sections) == len(sizes) and not any(p.text for p in doc.paragraphs), name
    for i, (w, h) in enumerate(sizes):
        section, shape = doc.sections[i], doc.inline_shapes[i]
        assert section.orientation == (WD_ORIENT.LANDSCAPE if w > h else WD_ORIENT.PORTRAIT), (name, i + 1)
        assert (section.page_width.pt, section.page_height.pt) == (w, h), (name, i + 1)
        assert abs(shape.width / shape.height - w / h) < .001, (name, i + 1)
    return doc


def image_sizes(doc):
    return [(s.width.pt, s.height.pt) for s in doc.inline_shapes]


tables = reopen("tables.docx", 0)
assert len(tables.tables) == 2
a, b = tables.tables
assert len(a.rows) == len(a.columns) == 3
assert a.cell(0, 0)._tc is a.cell(1, 1)._tc
assert a.cell(1, 1).text == "核对 & <A>" and a.cell(0, 2).text == "00125"
assert b.cell(0, 0)._tc is not b.cell(1, 1)._tc and b.cell(1, 1).text == "kept"
assert [c.text for c in a.rows[2].cells] == ["3.5%", "001\tA", "1.0E-8\nB"]
a.cell(0, 0).text = "00011"
tables.save("tables-edited.docx")
assert reopen("tables-edited.docx", 0).tables[0].cell(1, 1).text == "00011"
print("PASS tables: native cells, safe spans, edited values, separate tables")

text = editable("editable.docx", pages)
text.paragraphs[-1].text = "校对 <B> 0007"
text.save("editable-edited.docx")
revised = pages[:-1] + [["校对 <B> 0007"]]
editable("editable-edited.docx", revised)
print("PASS editable: exact paragraphs, page breaks and text edit/reopen")

images = layout("layout.docx")
original = image_sizes(images)
for i, (w, h) in enumerate(sizes):
    width, height = original[i]
    assert .97 < width / w <= 1 and .97 < height / h <= 1, (i + 1, width, height)
shape = images.inline_shapes[1]
shape.width //= 2
shape.height //= 2
images.save("layout-edited.docx")
resized = image_sizes(layout("layout-edited.docx"))
assert resized == image_sizes(images) and resized[1] != original[1], resized
print("PASS layout: mixed sections, JPEG relationships, image resize/reopen")

mixed = Document("mixed.docx")
assert abs(mixed.sections[0].page_width.pt - 595.3) < 0.2
assert abs(mixed.sections[0].page_height.pt - 841.89) < 0.2
assert mixed.sections[0].left_margin.pt == 0
# The footer is centered at y=818 with 8.8 pt leading on a 841.9 pt page.
assert mixed.sections[0].bottom_margin.twips == 566
assert mixed.sections[0].footer_distance.twips == 390
footer_run, = mixed.sections[0].footer.paragraphs[0].runs
assert footer_run.text == "請求書" and footer_run.font.size.pt == 7
body = "\n".join(p.text for p in mixed.paragraphs)
cells = [cell.text for table in mixed.tables for row in table.rows for cell in row.cells]
footer = "\n".join(p.text for section in mixed.sections for p in section.footer.paragraphs)
blob = body + "\n" + "\n".join(cells) + "\n" + footer
for token in ("金额", "Amount", "1,250.00", "00125", "(17.25)", "請求書"):
    assert token in blob, token
assert blob.index("金额") < blob.index("Amount") < blob.index("請求書")
font_sizes = []
blocks = list(mixed.paragraphs) + [p for table in mixed.tables for row in table.rows for cell in row.cells for p in cell.paragraphs]
for paragraph in blocks:
    if paragraph.text in {"金额", "Amount"}:
        font_sizes.extend(run.font.size.pt for run in paragraph.runs if run.font.size)
assert font_sizes and min(font_sizes) >= 6, font_sizes
with ZipFile("mixed.docx") as archive:
    pngs = [name for name in archive.namelist() if name.startswith("word/media/") and name.endswith(".png")]
    assert len(pngs) == 1, pngs
    logo = Image.open(__import__("io").BytesIO(archive.read(pngs[0])))
    assert logo.mode in ("RGBA", "LA") and logo.getextrema()[-1][0] == 0
    xml = archive.read("word/document.xml")
    assert b"wps:wsp" in xml and b"srgbClr val=\"366092\"" in xml
    assert b"PingFang SC" in xml and b"Helvetica Neue" in xml
    assert b"<w:b/>" in xml and b"<w:i/>" in xml
    assert b'w:color w:val="FFFFFF"' in xml and b'w:color w:val="366092"' in xml
    assert b'srgbClr val="8AA0B8"' in xml
    # 0.28 pt * 12700 EMU/pt
    assert b'a:ln w="3556"' in xml
    assert b"footerReference" in xml and b"footer1.xml" in archive.read("word/_rels/document.xml.rels")
    assert "請求書".encode() in archive.read("word/footer1.xml")
    assert xml.count(b"<w:sectPr>") == 1
print("PASS mixed: A4 page, transparent logo, DrawingML rules, bilingual labels, amounts, footer")

soffice = shutil.which("soffice") or shutil.which("/Applications/LibreOffice.app/Contents/MacOS/soffice")
if not soffice:
    print("SKIP PDF rendering (soffice not found)")
    raise SystemExit(0)

import fitz

profile = (Path.cwd() / "lo-profile").as_uri()
subprocess.run([soffice, f"-env:UserInstallation={profile}", "--headless", "--convert-to", "pdf",
                "editable.docx", "editable-edited.docx", "layout.docx", "layout-edited.docx", "tables.docx", "tables-edited.docx", "mixed.docx", "dense.docx"],
               check=True, timeout=90)

with fitz.open("dense.pdf") as printed:
    assert len(printed) == 1
    amount_rows = []
    for i, value in enumerate(("12.01", "22.02", "32.03", "42.04")):
        box, = printed[0].search_for(value)
        assert abs(box.x0 - 480) < 2 and abs((box.y0 + box.y1) / 2 - (812.5 + i*5)) < 2, (value, box)
        amount_rows.append(box.y0)
    assert min(b-a for a, b in zip(amount_rows, amount_rows[1:])) > 4.5
    print("PASS dense.pdf: four small footer amounts, same column, distinct positions")

with fitz.open("mixed.pdf") as printed:
    assert len(printed) == 1, "unexpected trailing page"
    content = "".join(printed[0].get_text().split())
    for value in ["1,250.00", "00125", "(17.25)", "Amount", "Firsttightline", "Thirdtightline", "末行说明", "請求書"]:
        assert content.count(value) == 1, (value, content)
    assert printed[0].get_image_info(), "missing logo"
    print("PASS mixed.pdf: single page, logo, amounts, footer")

for name, copies in [("tables.pdf", 2), ("tables-edited.pdf", 1)]:
    with fitz.open(name) as pdf:
        assert len(pdf) == 1
        content = pdf[0].get_text()
        for key in ("00125", "-12.05", "3.5%", "1.0E-8"):
            assert content.count(key) == 2, key
        assert content.count("kept") == 1 and content.count("<A>") == copies
        assert content.count("00011") == 2 - copies
        print("PASS", name, "merged and unmerged table content")

for name, expected in [("editable.pdf", pages), ("editable-edited.pdf", revised)]:
    with fitz.open(name) as pdf:
        assert len(pdf) == len(expected), (name, len(pdf))
        for i, page in enumerate(pdf):
            assert not page.get_image_info(), (name, i + 1, "unexpected image")
            # PDF extraction can turn tabs and runs of spaces into line breaks.
            body = "".join(page.get_text().split())
            assert body == "".join("".join(expected[i]).split()), (name, i + 1, body)
        print(f"PASS {name}: {len(pdf)} text pages, no images")

for name, expected in [("layout.pdf", original), ("layout-edited.pdf", resized)]:
    with fitz.open(name) as pdf:
        assert len(pdf) == len(sizes), (name, len(pdf))
        for i, page in enumerate(pdf):
            w, h = sizes[i]
            assert abs(page.rect.width - w) < 1 and abs(page.rect.height - h) < 1, (name, i + 1, page.rect)
            assert not page.get_text().strip(), (name, i + 1, "unexpected text")
            pictures = page.get_image_info()
            assert len(pictures) == 1, (name, i + 1, len(pictures))
            box = fitz.Rect(pictures[0]["bbox"])
            width, height = expected[i]
            assert abs(box.width - width) < 1 and abs(box.height - height) < 1, (name, i + 1, box)
            # Rect.get_area is missing in some PyMuPDF releases.
            visible = box & page.rect
            assert visible.width * visible.height > .99 * box.width * box.height, (name, i + 1, "clipped", box)
            # A resized image may be top-aligned, leaving the page center blank.
            pix = page.get_pixmap(matrix=fitz.Matrix(.25, .25), clip=box)
            rgb = pix.pixel(pix.width // 2, pix.height // 2)
            assert max(abs(a - b) for a, b in zip(rgb, colors[i])) < 20, (name, i + 1, rgb)
        print(f"PASS {name}: {len(pdf)} pages, one visible image per page in source order")
PY

# Also re-open, edit and print sparse amount columns and mixed footer graphics.
if command -v soffice >/dev/null || [[ -x /Applications/LibreOffice.app/Contents/MacOS/soffice ]]; then
    python3 -B "$repo/scripts/check-word-alignment.py"
fi
