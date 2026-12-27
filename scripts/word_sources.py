"""Shared source list for both standalone Swift Word checks."""
from pathlib import Path
import sys


def sources():
    root = Path(__file__).resolve().parents[1] / "Core"
    names = [
        "WordDocument", "WordPage", "WordAmount", "WordPageAssembly", "WordLayout",
        "WordQuality", "ExtractedTable", "OfficeArchive", "OfficeText", "DocumentMarkdown",
    ]
    # OfficeText uses DocumentMarkdown's PDFKit branch on macOS. The PDF
    # writer and visibility checks in that branch share the scan policy.
    if sys.platform == "darwin":
        names.extend([
            "PDFBook", "PDFProcessor", "PDFPageText", "PDFRaster", "PDFSearch", "PDFTextVisibility",
            "PDFPaintCoverage", "WordGlyphBox", "CompressionPolicy", "CompressionScan",
        ])
    return [root / (name + ".swift") for name in names]


if __name__ == "__main__":
    for file in sources():
        print(file)
