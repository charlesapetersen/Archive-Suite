#!/usr/bin/env python3
"""Regenerate the original ArchiveOCR font constant in GlyphlessPDF.swift (requires fontTools)."""

from base64 import b64encode
from io import BytesIO
from textwrap import wrap

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen


font = FontBuilder(1000, isTTF=True)
names = [".notdef", "blank"]
font.setupGlyphOrder(names)
font.setupCharacterMap({32: "blank"})
# A zero-area contour supplies the em bounds MuPDF needs for text selection.
pen = TTGlyphPen(None)
pen.moveTo((0, -230))
pen.lineTo((600, 770))
pen.lineTo((0, -230))
pen.closePath()
font.setupGlyf({".notdef": TTGlyphPen(None).glyph(), "blank": pen.glyph()})
font.setupHorizontalMetrics({name: (600, 0) for name in names})
font.setupHorizontalHeader(ascent=770, descent=-230)
font.setupNameTable({
    "familyName": "Archive OCR",
    "styleName": "Regular",
    "uniqueFontIdentifier": "ArchiveOCR",
    "fullName": "Archive OCR",
    "psName": "ArchiveOCR",
    "version": "Version 1.0",
})
font.setupOS2(sTypoAscender=770, sTypoDescender=-230, sTypoLineGap=0, sCapHeight=770,
              usWinAscent=770, usWinDescent=230, fsType=0)
font.setupPost(isFixedPitch=1)
font.font.recalcTimestamp = False
font.font["head"].created = font.font["head"].modified = 0xE5000000
data = BytesIO()
font.save(data)
print("\n".join("        " + line for line in wrap(b64encode(data.getvalue()).decode(), 96)))
