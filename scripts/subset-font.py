#!/usr/bin/env python3
"""Subset the Akt variable font to exactly what the website uses.

Collects every character the site can display (text in docs/*.html, including
alt/placeholder/title text, plus string literals in docs/*.js) and the font-weight
range used in docs/*.css, then writes docs/fonts/akt-subset.woff2 with only those
glyphs and that slice of the weight axis. Re-run whenever the site's text changes:

    .venv-fonts/bin/python scripts/subset-font.py

Needs fontTools + brotli (pip install fonttools brotli). Never deletes anything;
the output file is overwritten in place.
"""
import html
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "fonts-src" / "akt" / "Akt[wght].ttf"
DOCS = ROOT / "docs"
OUT = DOCS / "fonts" / "akt-subset.woff2"
# Text inside these elements is not drawn in Akt (code uses the system monospace).
SKIP = {"script", "style", "code", "pre", "svg"}
SHOWN_ATTRS = {"alt", "placeholder", "title", "value"}


class TextCollector(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.depth = 0
        self.chars = set()

    def handle_starttag(self, tag, attrs):
        if tag in SKIP:
            self.depth += 1
        for name, value in attrs:
            if name in SHOWN_ATTRS and value:
                self.chars.update(value)

    def handle_endtag(self, tag):
        if tag in SKIP and self.depth:
            self.depth -= 1

    def handle_data(self, data):
        if not self.depth:
            self.chars.update(data)


def site_chars():
    collector = TextCollector()
    for page in sorted(DOCS.glob("*.html")):
        collector.feed(page.read_text(encoding="utf-8"))
    chars = collector.chars
    for script in sorted(DOCS.glob("*.js")):
        for literal in re.findall(r'"((?:[^"\\]|\\.)*)"', script.read_text(encoding="utf-8")):
            chars.update(html.unescape(literal))
    chars = {c for c in chars if c.isprintable() or c == " "}
    chars.add(" ")
    chars.add(" ")  # non-breaking space from &nbsp;
    return "".join(sorted(chars))


def weight_range():
    weights = set()
    keywords = {"normal": 400, "bold": 700}
    for css in sorted(DOCS.glob("*.css")):
        for value in re.findall(r"font-weight\s*:\s*([^;}\s]+)", css.read_text(encoding="utf-8")):
            if value.isdigit():
                weights.add(int(value))
            elif value in keywords:
                weights.add(keywords[value])
    weights.add(400)  # body text default
    weights.add(700)  # <strong>, <h1>-<h3> browser defaults
    return min(weights), max(weights)


def main():
    if not SOURCE.exists():
        sys.exit(f"Missing {SOURCE}")
    text = site_chars()
    low, high = weight_range()
    font = TTFont(SOURCE, lazy=False)
    options = subset.Options()
    options.layout_features = ["kern", "liga", "calt", "ccmp", "locl", "mark", "mkmk"]
    options.name_IDs = ["*"]
    options.name_legacy = True
    options.notdef_outline = True
    options.drop_tables += ["meta"]
    subsetter = subset.Subsetter(options)
    subsetter.populate(text=text)
    subsetter.subset(font)
    # Keep only the slice of the weight axis the CSS uses.
    limits = {"wght": low} if low == high else {"wght": (low, high)}
    font = instancer.instantiateVariableFont(font, limits)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    font.flavor = "woff2"
    font.save(OUT)
    glyphs = len(font.getGlyphOrder())
    print(f"{OUT.relative_to(ROOT)}: {OUT.stat().st_size} bytes, {glyphs} glyphs, "
          f"{len(text)} characters, wght {low}-{high}")
    print("characters:", text)


if __name__ == "__main__":
    main()
