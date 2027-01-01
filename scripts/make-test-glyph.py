"""Emit the hex literal used in CIDFontFixture.swift. Optional, not run by CI.

The only outline is an original drawing made from three contours below.
No system fonts, third-party artwork or input documents are read.
Reproduce with Python 3.12 and fonttools 4.61.1.
"""
from io import BytesIO
from textwrap import wrap
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

builder = FontBuilder(1000, isTTF=True)
builder.setupGlyphOrder([".notdef", "uni4E2D"])
builder.setupCharacterMap({0x4E2D: "uni4E2D"})
pen = TTGlyphPen(None)
for path in [
    [(455, -70), (455, 220), (90, 220), (90, 770), (455, 770), (455, 890),
     (545, 890), (545, 770), (910, 770), (910, 220), (545, 220), (545, -70)],
    [(170, 300), (455, 300), (455, 690), (170, 690)],
    [(545, 300), (830, 300), (830, 690), (545, 690)],
]:
    pen.moveTo(path[0])
    for point in path[1:]:
        pen.lineTo(point)
    pen.closePath()
builder.setupGlyf({".notdef": TTGlyphPen(None).glyph(), "uni4E2D": pen.glyph()})
builder.setupHorizontalMetrics({".notdef": (1000, 0), "uni4E2D": (1000, 90)})
builder.setupHorizontalHeader(ascent=900, descent=-100)
builder.setupNameTable({
    "familyName": "ITB Fixture Glyph", "styleName": "Regular", "fullName": "ITB Fixture Glyph Regular",
    "uniqueFontIdentifier": "ITB Fixture Glyph 1.0", "psName": "ITBFixtureGlyph-Regular", "version": "Version 1.0",
})
builder.setupOS2(sTypoAscender=900, sTypoDescender=-100, usWinAscent=900, usWinDescent=100,
                 fsType=0, sCapHeight=770, sxHeight=550)
builder.setupPost(keepGlyphNames=False)
builder.setupMaxp()
builder.font["head"].created = builder.font["head"].modified = 3800000000
builder.font.recalcTimestamp = False
output = BytesIO()
builder.save(output)
font = TTFont(BytesIO(output.getvalue()), checkChecksums=2)
assert font.getGlyphID(font.getBestCmap()[0x4E2D]) == 1
assert font.getBestCmap().keys() == {0x4E2D}
print("\n".join(wrap(output.getvalue().hex().upper(), 96)))
