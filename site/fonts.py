"""Cuts the display fonts down to the characters the site uses, and draws the outline of 羽.

First:  node build.mjs --chars
Then:   python3 fonts.py <folder with NotoSerifSC_wght.ttf and LXGWWenKai-Medium.ttf>
Needs:  pip install fonttools brotli

Both fonts are under the SIL Open Font License (fonts/OFL-*.txt). A cut-down font is a modified
version, so it gets its own name; the copyright and licence entries stay in the file.
"""
import pathlib
import sys

from fontTools import subset
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

source, here = pathlib.Path(sys.argv[1]), pathlib.Path(__file__).resolve().parent


def cut(font, text, name, out):
    options = subset.Options()
    options.flavor, options.hinting = "woff2", False
    options.layout_features = ["kern", "halt", "palt", "locl", "ccmp", "liga"]
    options.name_IDs = [0, 13, 14]
    cutter = subset.Subsetter(options)
    cutter.populate(text=text)
    cutter.subset(font)
    for number, value in ((1, name), (2, "Regular"), (4, name), (6, name.replace(" ", ""))):
        font["name"].setName(value, number, 3, 1, 0x409)
    path = here / "fonts" / out
    subset.save_font(font, str(path), options)
    print(out, len(text), "characters", path.stat().st_size, "bytes")


for language in ("zh", "en"):
    song = instantiateVariableFont(TTFont(source / "NotoSerifSC_wght.ttf"), {"wght": 900})
    cut(song, (here / f"fonts/song.{language}.txt").read_text(encoding="utf-8"), "Oribar Song", f"song.{language}.woff2")

kai = TTFont(source / "LXGWWenKai-Medium.ttf")
glyphs, feather = kai.getGlyphSet(), kai.getBestCmap()[ord("羽")]
bounds = BoundsPen(glyphs)
glyphs[feather].draw(bounds)
x0, y0, x1, y1 = bounds.bounds
scale = 52 / max(x1 - x0, y1 - y0)
pen = SVGPathPen(glyphs, ntos=lambda n: f"{n:.1f}".rstrip("0").rstrip("."))
glyphs[feather].draw(TransformPen(pen, (scale, 0, 0, -scale, 50 - scale * (x0 + x1) / 2, 50 + scale * (y0 + y1) / 2)))
(here / "src/glyph.txt").write_text(pen.getCommands() + "\n")
cut(kai, "网易云音乐", "Oribar Kai", "kai.woff2")
