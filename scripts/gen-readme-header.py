#!/usr/bin/env python3
"""Generate assets/readme/*.svg, the pictures of the header of README.md.

Run after a change of a label or of the design (a second run writes the same bytes):

    npm ci --prefix site --ignore-scripts
    python3 -m venv .tmp/readme-header-venv
    .tmp/readme-header-venv/bin/pip install --only-binary=:all: fonttools==4.69.1 brotli==1.2.1 uharfbuzz==0.57.0
    .tmp/readme-header-venv/bin/python scripts/gen-readme-header.py

The header has three pictures: `brand` over the full width, and below it `docs` and `tutorial`, each
half as wide. README.md makes each one a link. A picture has a wide and a narrow drawing, and each
drawing has the light and the dark colours of the site.

An SVG in an `<img>` cannot load a font, so all text is outlines of the site's font, which
site/package-lock.json pins.

README.md selects the drawing with `<source media=...>`. When a reader chose a theme on GitHub, a
script of GitHub makes each source with the text `prefers-color-scheme: dark` match always. The
narrow dark source must therefore have no space after the colon, or a desktop shows the narrow
drawing. The markup must also have no space between two links, because it would break the row.
"""
import io
import re
from pathlib import Path

import uharfbuzz as hb
from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parent.parent
FONT = ROOT / "site/node_modules/@fontsource-variable/archivo/files/archivo-latin-wdth-normal.woff2"
LOGO = ROOT / "assets/logo/logo-min.svg"
OUT = ROOT / "assets/readme"

# The tokens of site/app.css: `bg`, `ink` and `halo`. The other half has `bg` and `ink` swapped, as
# `field` and `on` are.
THEMES = {
    "light": {"bg": "#eef8fb", "ink": "#162346", "halo": "#fff"},
    "dark": {"bg": "#162346", "ink": "#eef8fb", "halo": "#000"},
}
MOTTO = "An unapologetic fusion of ideas"
TITLE_WEIGHT = 900
TITLE_TRACKING = -0.055  # em, as the title of the site's poster
SUBTITLE_WEIGHT = 700


def load_face():
    """HarfBuzz reads no WOFF2, so fontTools unpacks the font."""
    font = TTFont(FONT)
    font.flavor = None
    unpacked = io.BytesIO()
    font.save(unpacked)
    return hb.Face(unpacked.getvalue())


FACE = load_face()


def num(value):
    text = f"{value:.1f}"
    return "0" if text == "-0.0" else text.removesuffix(".0")


def outline(text, size, weight, tracking=0.0):
    """The path data of a line of text whose baseline starts at 0,0, and its width."""
    font = hb.Font(FACE)
    font.set_variations({"wght": weight})
    buffer = hb.Buffer()
    buffer.add_str(text)
    buffer.guess_segment_properties()
    hb.shape(font, buffer, {"kern": True, "liga": False})

    scale = size / FACE.upem
    path = []
    left = 0.0

    def command(letter):
        def add(*args):
            points = args[:-1]  # the last argument is the user data of HarfBuzz
            pairs = zip(points[::2], points[1::2])
            path.append(letter + " ".join(f"{num(left + x * scale)} {num(-y * scale)}" for x, y in pairs))
        return add

    draw = hb.DrawFuncs()
    draw.set_move_to_func(command("M"))
    draw.set_line_to_func(command("L"))
    draw.set_quadratic_to_func(command("Q"))
    draw.set_cubic_to_func(command("C"))
    draw.set_close_path_func(command("Z"))
    for glyph, position in zip(buffer.glyph_infos, buffer.glyph_positions):
        if glyph.codepoint == 0:
            raise SystemExit(f"gen-readme-header: {FONT.name} has no glyph for a character of {text!r}")
        font.draw_glyph(glyph.codepoint, draw, None)
        left += position.x_advance * scale + tracking * size
    return "".join(path), left - tracking * size


def line(x, y, text, size, weight, fill, tracking=0.0):
    data, _ = outline(text, size, weight, tracking)
    return f'<path transform="translate({num(x)} {num(y)})" fill="{fill}" d="{data}"/>'


def underlined(x, y, text, size, fill):
    _, width = outline(text, size, SUBTITLE_WEIGHT)
    return (line(x, y, text, size, SUBTITLE_WEIGHT, fill)
            + f'<rect x="{num(x)}" y="{num(y + size * 0.27)}" width="{num(width)}" height="2" fill="{fill}"/>')


def arrow(cx, cy, length, stroke_width, color):
    """An arrow to the right with its middle at cx,cy."""
    head = length * 0.36
    tip = cx + length / 2 - stroke_width * 0.7
    return (f'<path d="M{num(cx - length / 2)} {num(cy)}H{num(tip)}'
            f'M{num(tip - head)} {num(cy - head)}L{num(tip)} {num(cy)}L{num(tip - head)} {num(cy + head)}"'
            f' fill="none" stroke="{color}" stroke-width="{num(stroke_width)}"/>')


def logo(x, y, size, halo):
    """The logo with its outer path once more behind it as an outline, as in site/Logo.boink."""
    source = LOGO.read_text(encoding="utf-8")
    view_box = re.search(r'viewBox="([^"]+)"', source)[1]
    art = re.search(r"</title>(.*)</svg>", source, re.S)[1].replace("\n", "")
    outer_path = re.search(r' d="([^"]+)"', art)[1]
    halo_px = 6
    stroke_width = 2 * halo_px * float(view_box.split()[2]) / size
    return (f'<svg x="{x}" y="{y}" width="{size}" height="{size}" viewBox="{view_box}" overflow="visible">'
            f'<path d="{outer_path}" fill="{halo}" stroke="{halo}" stroke-width="{num(stroke_width)}" stroke-linejoin="round"/>'
            f"{art}</svg>")


def document(width, height, body):
    # `none`: the browser rounds the box of a picture to whole pixels. The drawing must fill that
    # box, or a line of the page shows between two pictures.
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}"'
            f' viewBox="0 0 {width} {height}" preserveAspectRatio="none">{body}</svg>\n')


def background(width, height, color, x=0):
    return f'<rect x="{x}" width="{width}" height="{height}" fill="{color}"/>'


def brand(theme, narrow):
    bg, ink, halo = theme["bg"], theme["ink"], theme["halo"]
    if narrow:
        width, height = 360, 60
        return document(width, height, background(width, height, bg) + logo(16, 14, 32, halo)
                        + line(62, 38, "Boink", 22, 800, ink, -0.02))
    # The upper part of the two halves below.
    width, height = 840, 68
    half = width // 2
    return document(width, height, background(half, height, ink) + background(half, height, bg, half)
                    + logo(24, 20, 32, halo) + line(70, 43, "Boink", 21, 800, bg, -0.02)
                    + line(half + 24, 42, MOTTO, 17, 700, ink))


# The places in a drawing of one half, in px. `title` is x, y and size, `subtitle` is x, size and the
# y of each line, `disc` is the centre and the radius, `arrow` is the length and the stroke width.
WIDE = {"size": (420, 236), "title": (20, 84, 96), "subtitle": (24, 22, (170, 203)),
        "disc": (324, 134, 74), "arrow": (68, 9)}
NARROW = {"size": (180, 188), "title": (12, 49, 41), "subtitle": (14, 17, (145, 170)),
          "disc": (126, 80, 41), "arrow": (42, 5.5)}


def half(title, subtitle_lines, paper, ink, places):
    """One link: a title, a subtitle and an arrow in a disc. The title has the colour of the paper
    where it is in the disc, as on the poster of the site (site/Poster.boink)."""
    width, height = places["size"]
    title_x, title_y, title_size = places["title"]
    subtitle_x, subtitle_size, baselines = places["subtitle"]
    cx, cy, radius = places["disc"]
    data, _ = outline(title, title_size, TITLE_WEIGHT, TITLE_TRACKING)

    circle = f'<circle cx="{cx}" cy="{cy}" r="{radius}"'
    title_at = f'href="#title" x="{title_x}" y="{title_y}"'
    body = [
        f'<defs><path id="title" d="{data}"/><clipPath id="disc">{circle}/></clipPath></defs>',
        background(width, height, paper),
        f'<use {title_at} fill="{ink}"/>',
        f'{circle} fill="{ink}"/>',
        f'<g clip-path="url(#disc)"><use {title_at} fill="{paper}"/></g>',
        arrow(cx, cy, *places["arrow"], paper),
    ]
    body += [underlined(subtitle_x, y, text, subtitle_size, ink) for y, text in zip(baselines, subtitle_lines, strict=True)]
    return document(width, height, "".join(body))


def docs(theme, narrow):
    return half("Docs", ("The language,", "each platform"), theme["ink"], theme["bg"], NARROW if narrow else WIDE)


def tutorial(theme, narrow):
    return half("Tutorial", ("Short lessons,", "one by one"), theme["bg"], theme["ink"], NARROW if narrow else WIDE)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for draw in (brand, docs, tutorial):
        for theme_name, theme in THEMES.items():
            for narrow in (False, True):
                name = f"{draw.__name__}{'-narrow' if narrow else ''}-{theme_name}.svg"
                (OUT / name).write_text(draw(theme, narrow), encoding="utf-8")


if __name__ == "__main__":
    main()
