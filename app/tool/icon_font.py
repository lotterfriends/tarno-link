"""Baut fonts/TarnoIcons.ttf aus tool/icons/*.svg (braucht: pip install fonttools).

Aufruf im Ordner app: python3 tool/icon_font.py
Codepunkte nicht ändern; lib/icons.dart verweist darauf.
"""
import re
from pathlib import Path

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path

CODEPOINTS = {'poop': 0xE000}
EM = 960  # 24er-Raster mal 40

app = Path(__file__).resolve().parent.parent
glyphs = {'.notdef': TTGlyphPen(None).glyph()}
for name in CODEPOINTS:
    svg = (app / 'tool/icons' / f'{name}.svg').read_text()
    pen = TTGlyphPen(None)
    scaled = TransformPen(Cu2QuPen(pen, 0.5), (EM / 24, 0, 0, -EM / 24, 0, EM))
    for path in re.findall(r'<path[^>]*\sd="([^"]+)"', svg):
        parse_path(path, scaled)
    glyphs[name] = pen.glyph()

font = FontBuilder(EM, isTTF=True)
font.setupGlyphOrder(list(glyphs))
font.setupCharacterMap({code: name for name, code in CODEPOINTS.items()})
font.setupGlyf(glyphs)
font.setupHorizontalMetrics(
    {name: (EM, getattr(glyph, 'xMin', 0)) for name, glyph in glyphs.items()})
font.setupHorizontalHeader(ascent=EM, descent=0)
font.setupNameTable({'familyName': 'TarnoIcons', 'styleName': 'Regular'})
font.setupOS2(sTypoAscender=EM, sTypoDescender=0, usWinAscent=EM, usWinDescent=0)
font.setupPost()
font.save(app / 'fonts/TarnoIcons.ttf')
