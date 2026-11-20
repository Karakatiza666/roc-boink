#!/usr/bin/env python3
"""Turn Taffy's XML layout fixtures into Zig data for test/fixtures.zig.

Usage: python3 -I test/gen_fixtures.py <taffy checkout>/tests/xml test/generated

For each suite (block, flex, blockflex, leaf, contain, float) it writes
test/generated/<suite>.zig: a slice of `Fixture` values, each holding the nodes of one test in
pre-order (parent index, style, Ahem text, expected box). The style parsing mirrors
`build_style` in Taffy's tests/xml.rs, with a tiny CSS value parser for the value shapes the
fixtures use, including grid track lists, `repeat()`, `minmax()` and grid placements. Fixtures
the generator cannot express are listed as skipped (none at present).
"""

import os
import re
import sys
import xml.etree.ElementTree as ET

SUITES = ["block", "flex", "blockflex", "leaf", "contain", "float", "grid", "gridflex", "blockgrid"]


class Unsupported(Exception):
    pass


def num(v):
    f = float(v)
    if f == int(f) and abs(f) < 1e9:
        return str(int(f))
    return repr(f)


def length(v):
    v = v.strip()
    m = re.fullmatch(r"(-?[\d.]+(?:e-?\d+)?)px", v)
    if m:
        return ".px(%s)" % num(m.group(1))
    m = re.fullmatch(r"(-?[\d.]+(?:e-?\d+)?)%", v)
    if m:
        return ".percent(%r)" % (float(m.group(1)) / 100.0)
    m = re.fullmatch(r"-?[\d.]+", v)
    if m and float(v) == 0:
        return ".zero"
    kw = {
        "auto": ".auto",
        "min-content": ".min_content",
        "max-content": ".max_content",
        "fit-content": ".fit_content",
        "stretch": ".stretch",
        "content": ".content",
    }
    if v in kw:
        return kw[v]
    m = re.fullmatch(r"fit-content\((-?[\d.]+)(px|%)\)", v)
    if m:
        if m.group(2) == "px":
            return ".fitContentPx(%s)" % num(m.group(1))
        return ".fitContentPercent(%r)" % (float(m.group(1)) / 100.0)
    raise Unsupported("length " + v)


def enum(v, table, what):
    if v not in table:
        raise Unsupported("%s %s" % (what, v))
    return table[v]


ITEMS_KW = {
    "normal": "normal", "start": "start", "end": "end", "flex-start": "flex_start", "flex-end": "flex_end",
    "self-start": "self_start", "self-end": "self_end", "center": "center", "baseline": "baseline", "stretch": "stretch",
}
CONTENT_KW = {
    "normal": "normal", "start": "start", "end": "end", "flex-start": "flex_start", "flex-end": "flex_end",
    "center": "center", "stretch": "stretch", "space-between": "space_between", "space-evenly": "space_evenly",
    "space-around": "space_around",
}


def align(v, table):
    parts = v.split()
    safety = "default"
    if parts[0] in ("safe", "unsafe"):
        safety = parts[0]
        parts = parts[1:]
    if len(parts) != 1 or parts[0] not in table:
        raise Unsupported("alignment " + v)
    if safety == "safe" and parts[0] in ("normal", "baseline", "stretch"):
        raise Unsupported("alignment " + v)
    s = ".{ .keyword = .%s" % table[parts[0]]
    if safety != "default":
        s += ", .safety = .%s" % safety
    return s + " }"


def flex_wrap(v):
    words = v.split()
    wrap, balance = None, False
    for w in words:
        if w == "balance":
            balance = True
        elif w in ("wrap", "wrap-reverse", "nowrap"):
            wrap = w
        else:
            raise Unsupported("flex-wrap " + v)
    if balance:
        if wrap == "nowrap":
            raise Unsupported("flex-wrap " + v)
        return ".balance_reverse" if wrap == "wrap-reverse" else ".balance"
    return {"wrap": ".wrap", "wrap-reverse": ".wrap_reverse", "nowrap": ".no_wrap"}[wrap]


def contain(v):
    if v == "none":
        return ".none"
    if v == "content":
        return ".content"
    fields = []
    for w in v.split():
        if w == "layout":
            fields.append(".layout = true")
        elif w == "paint":
            fields.append(".paint = true")
        elif w == "style":
            pass
        else:
            raise Unsupported("contain " + v)
    return ".{ %s }" % ", ".join(fields) if fields else ".none"


def build_style(a):
    """Non-default Style fields (Zig field initialisers), following tests/xml.rs build_style."""
    out = []

    def get(k):
        return a.get(k)

    if get("display") is not None:
        out.append(".display = " + enum(get("display"), {"none": ".none", "flex": ".flex", "block": ".block", "flow-root": ".flow_root", "grid": ".grid"}, "display"))
    if get("direction") is not None:
        out.append(".direction = ." + enum(get("direction"), {"ltr": "ltr", "rtl": "rtl"}, "direction"))
    if get("box-sizing") is not None:
        out.append(".box_sizing = ." + enum(get("box-sizing"), {"border-box": "border_box", "content-box": "content_box"}, "box-sizing"))
    ov = {"visible": "visible", "hidden": "hidden", "clip": "clip", "scroll": "scroll"}
    ox, oy = get("overflow-x"), get("overflow-y")
    if ox is not None or oy is not None:
        out.append(".overflow = .{ .x = .%s, .y = .%s }" % (enum(ox or "visible", ov, "overflow"), enum(oy or "visible", ov, "overflow")))
    if get("scrollbar-width") is not None:
        out.append(".scrollbar_width = " + num(get("scrollbar-width")))
    if get("contain") is not None:
        out.append(".contain = " + contain(get("contain")))
    if get("float") is not None:
        out.append(".float = ." + enum(get("float"), {"left": "left", "right": "right", "none": "none"}, "float"))
    if get("clear") is not None:
        out.append(".clear = ." + enum(get("clear"), {"left": "left", "right": "right", "both": "both", "none": "none"}, "clear"))
    if get("position") is not None:
        out.append(".position = ." + enum(get("position"), {"static": "static", "relative": "relative", "absolute": "absolute", "fixed": "fixed", "sticky": "sticky"}, "position"))

    def size_field(name, wk, hk, default):
        w, h = get(wk), get(hk)
        if w is None and h is None:
            return
        out.append(".%s = .{ .width = %s, .height = %s }" % (name, length(w) if w else default, length(h) if h else default))

    size_field("size", "width", "height", ".auto")
    size_field("min_size", "min-width", "min-height", ".auto")
    size_field("max_size", "max-width", "max-height", ".auto")

    def rect_field(name, prefix, suffix, default):
        keys = [prefix + s + suffix for s in ("left", "right", "top", "bottom")]
        vals = [get(k) for k in keys]
        if all(v is None for v in vals):
            return
        l, r, t, b = [length(v) if v is not None else default for v in vals]
        out.append(".%s = .{ .left = %s, .right = %s, .top = %s, .bottom = %s }" % (name, l, r, t, b))

    rect_field("inset", "", "", ".auto")
    rect_field("margin", "margin-", "", ".zero")
    rect_field("padding", "padding-", "", ".zero")
    rect_field("border", "border-", "", ".zero")
    cg, rg = get("column-gap"), get("row-gap")
    if cg is not None or rg is not None:
        out.append(".gap = .{ .width = %s, .height = %s }" % (length(cg) if cg else ".zero", length(rg) if rg else ".zero"))
    if get("aspect-ratio") is not None:
        ar = get("aspect-ratio")
        m = re.fullmatch(r"\s*([\d.]+)\s*(?:/\s*([\d.]+))?\s*", ar)
        if not m:
            raise Unsupported("aspect-ratio " + ar)
        val = float(m.group(1)) / (float(m.group(2)) if m.group(2) else 1.0)
        out.append(".aspect_ratio = %r" % val)
    if get("align-items") is not None:
        out.append(".align_items = " + align(get("align-items"), ITEMS_KW))
    if get("justify-items") is not None:
        out.append(".justify_items = " + align(get("justify-items"), ITEMS_KW))
    for k, f in (("align-self", "align_self"), ("justify-self", "justify_self")):
        v = get(k)
        if v is not None and v.strip().lower() != "auto":
            out.append(".%s = %s" % (f, align(v, ITEMS_KW)))
    if get("align-content") is not None:
        out.append(".align_content = " + align(get("align-content"), CONTENT_KW))
    if get("justify-content") is not None:
        out.append(".justify_content = " + align(get("justify-content"), CONTENT_KW))
    if get("text-align") is not None:
        out.append(".text_align = ." + enum(get("text-align"), {"auto": "auto", "-webkit-left": "legacy_left", "-webkit-right": "legacy_right", "-webkit-center": "legacy_center"}, "text-align"))
    if get("flex-direction") is not None:
        out.append(".flex_direction = ." + enum(get("flex-direction"), {"row": "row", "column": "column", "row-reverse": "row_reverse", "column-reverse": "column_reverse"}, "flex-direction"))
    if get("flex-wrap") is not None:
        out.append(".flex_wrap = " + flex_wrap(get("flex-wrap")))
    if get("flex-line-count") is not None:
        out.append(".flex_line_count = " + str(int(get("flex-line-count"))))
    if get("flex-grow") is not None:
        out.append(".flex_grow = " + num(get("flex-grow")))
    if get("flex-shrink") is not None:
        out.append(".flex_shrink = " + num(get("flex-shrink")))
    if get("flex-basis") is not None:
        out.append(".flex_basis = " + length(get("flex-basis")))
    for k, f in (("grid-template-rows", "rows"), ("grid-template-columns", "columns")):
        v = get(k)
        if v is not None:
            comps, names = parse_template(v)
            out.append(".grid_template_%s = &.{ %s }" % (f, ", ".join(comps)))
            out.append(".grid_template_%s_names = %s" % (f[:-1], names_literal(names)))
    for k, f in (("grid-auto-rows", "grid_auto_rows"), ("grid-auto-columns", "grid_auto_columns")):
        v = get(k)
        if v is not None:
            toks = Tokens(v)
            fns = []
            while not toks.done():
                fns.append(track_fn(toks))
            out.append(".%s = &.{ %s }" % (f, ", ".join(fns)))
    if get("grid-auto-flow") is not None:
        words = get("grid-auto-flow").split()
        dense = "dense" in words
        axis = "column" if "column" in words else "row"
        out.append(".grid_auto_flow = .%s%s" % (axis, "_dense" if dense else ""))
    for prop, field in (("grid-row", "grid_row"), ("grid-column", "grid_column")):
        st, en = get(prop + "-start"), get(prop + "-end")
        if st is not None or en is not None:
            out.append(".%s = .{ .start = %s, .end = %s }" % (field, placement(st), placement(en)))
    return out


def rle(track_list):
    """Run-length encode repeated tokens of a track list: `0px 0px 0px` -> `0px*3`."""
    out = []
    for tok in track_list.split():
        if out and out[-1][0] == tok:
            out[-1][1] += 1
        else:
            out.append([tok, 1])
    return " ".join(t if n == 1 else "%s*%d" % (t, n) for t, n in out)


class Tokens:
    """A tiny CSS tokenizer: idents, dimensions/numbers, ( ) [ ] , and function names."""

    def __init__(self, text):
        self.toks = re.findall(r"-?[\d.]+(?:e-?\d+)?[a-z%]*|[A-Za-z_-][A-Za-z0-9_-]*\(?|[\[\](),]", text)
        self.i = 0

    def done(self):
        return self.i >= len(self.toks)

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else None

    def next(self):
        t = self.peek()
        if t is None:
            raise Unsupported("unexpected end")
        self.i += 1
        return t

    def expect(self, t):
        if self.next() != t:
            raise Unsupported("expected " + t)


def max_fn(toks):
    t = toks.next()
    m = re.fullmatch(r"(-?[\d.]+)(px|%|fr)", t)
    if m:
        if m.group(2) == "px":
            return ".px(%s)" % num(m.group(1))
        if m.group(2) == "%":
            return ".percent(%r)" % (float(m.group(1)) / 100.0)
        return ".fr(%s)" % num(m.group(1))
    if t in ("auto", "min-content", "max-content"):
        return {"auto": ".auto", "min-content": ".min_content", "max-content": ".max_content"}[t]
    if t == "fit-content(":
        a = toks.next()
        toks.expect(")")
        m = re.fullmatch(r"(-?[\d.]+)(px|%)", a)
        if not m:
            raise Unsupported("fit-content " + a)
        if m.group(2) == "px":
            return ".fitContentPx(%s)" % num(m.group(1))
        return ".fitContentPercent(%r)" % (float(m.group(1)) / 100.0)
    raise Unsupported("track " + t)


def track_fn(toks):
    if toks.peek() == "minmax(":
        toks.next()
        mn = max_fn(toks)
        if mn.startswith(".fr") or mn.startswith(".fitContent"):
            raise Unsupported("minmax min " + mn)
        toks.expect(",")
        mx = max_fn(toks)
        toks.expect(")")
        return ".minmax(%s, %s)" % (mn, mx)
    # TrackSizingFunction's constructors share the Length names (`fr`/`fit-content` get an auto min).
    return max_fn(toks)


def line_names(toks):
    if toks.peek() != "[":
        return []
    toks.next()
    names = []
    while toks.peek() != "]":
        names.append(toks.next())
    toks.next()
    return names


def names_literal(groups):
    if not any(groups):
        return "&.{}"
    return "&.{ %s }" % ", ".join("&.{ %s }" % ", ".join('"%s"' % n for n in g) for g in groups)


def track_list(toks, stop):
    """`[names] track [names] track ... [names]`, up to `stop` (None = end of input)."""
    tracks, names = [], [line_names(toks)]
    while toks.peek() != stop:
        if toks.peek() == "repeat(":
            toks.next()
            count = toks.next()
            toks.expect(",")
            inner, inner_names = track_list(toks, ")")
            toks.expect(")")
            if count in ("auto-fill", "auto-fit"):
                cnt = "." + count.replace("-", "_")
            else:
                cnt = ".{ .count = %d }" % int(count)
            tracks.append(".{ .repeat = .{ .count = %s, .tracks = &.{ %s }, .line_names = %s } }" % (cnt, ", ".join(inner), names_literal(inner_names)))
        else:
            fn = track_fn(toks)
            tracks.append(fn if stop == ")" else ".{ .single = %s }" % fn)
        names.append(line_names(toks))
    if not tracks:
        raise Unsupported("empty track list")
    return tracks, names


def parse_template(v):
    toks = Tokens(v)
    if v.strip() == "none":
        return [], []
    return track_list(toks, None)


def placement(v):
    if v is None:
        return ".auto"
    words = v.split()
    span, number, ident = False, None, None
    for w in words:
        if w == "auto":
            if len(words) != 1:
                raise Unsupported("placement " + v)
            return ".auto"
        if w == "span":
            span = True
        elif re.fullmatch(r"-?\d+", w):
            if int(w) == 0:
                raise Unsupported("placement " + v)
            number = int(w)
        else:
            ident = w
    if span:
        if ident is None:
            return ".{ .span = %d }" % (number or 0)
        return '.{ .named_span = .{ .name = "%s", .count = %d } }' % (ident, number or 0)
    if ident is None:
        return ".{ .line = %d }" % number
    return '.{ .named_line = .{ .name = "%s", .index = %d } }' % (ident, number or 0)


def viewport(v):
    if v is None or v == "max-content":
        return ".max_content"
    if v == "min-content":
        return ".min_content"
    m = re.fullmatch(r"([\d.]+)(px)?", v)
    if not m:
        raise Unsupported("viewport " + v)
    return ".{ .definite = %s }" % num(m.group(1))


def elements(e):
    return [c for c in e if isinstance(c.tag, str)]


def gen_fixture(path):
    root = ET.parse(path).getroot()
    name = root.get("name") or os.path.splitext(os.path.basename(path))[0]
    rounding = root.get("use-rounding", "true") == "true"
    vp = root.find("viewport")
    inp = elements(root.find("input"))[0]
    exp = elements(root.find("expectations"))[0]
    nodes = []

    def walk(x, e, parent):
        idx = len(nodes)
        kids = elements(x)
        ekids = elements(e)
        fields = build_style(x.attrib)
        text = "null"
        vertical = False
        if not kids:
            if x.text is not None:
                t = x.text.strip()
                segs = [len(s.encode("utf-8")) for s in t.split("​")]
                text = "&.{ %s }" % ", ".join(str(s) for s in segs)
                vertical = "vertical" in (x.get("writing-mode") or "")
        sw, sh = e.get("scroll_width"), e.get("scroll_height")
        scroll = "null" if sw is None or sh is None else ".{ %s, %s }" % (num(sw), num(sh))
        tracks = ""
        if e.get("resolved-rows") is not None:
            tracks += ', .rows = "%s"' % rle(e.get("resolved-rows"))
        if e.get("resolved-columns") is not None:
            tracks += ', .columns = "%s"' % rle(e.get("resolved-columns"))
        style = ".{ %s }" % ", ".join(fields) if fields else ".{}"
        nodes.append(
            "    .{ .parent = %s, .style = %s, .text = %s%s, .expect = .{ %s, %s, %s, %s }, .scroll = %s%s },"
            % (
                "null" if parent is None else parent,
                style,
                text,
                ", .vertical = true" if vertical else "",
                num(e.get("x")), num(e.get("y")), num(e.get("width")), num(e.get("height")),
                scroll,
                tracks,
            )
        )
        for k, ek in zip(kids, ekids):
            walk(k, ek, idx)

    walk(inp, exp, None)
    head = '.{ .name = "%s", .rounding = %s, .viewport = .{ .width = %s, .height = %s }, .nodes = &.{\n' % (
        name, "true" if rounding else "false", viewport(vp.get("width")), viewport(vp.get("height")))
    return head + "\n".join(nodes) + "\n} },\n"


def main():
    src, dst = sys.argv[1], sys.argv[2]
    os.makedirs(dst, exist_ok=True)
    for suite in SUITES:
        files = sorted(f for f in os.listdir(os.path.join(src, suite)) if f.endswith(".xml"))
        body, skipped = [], []
        for f in files:
            try:
                body.append(gen_fixture(os.path.join(src, suite, f)))
            except Unsupported as e:
                skipped.append((f[:-4], str(e)))
        with open(os.path.join(dst, suite + ".zig"), "w") as out:
            out.write("// Generated by test/gen_fixtures.py from Taffy's tests/xml/%s. Do not edit.\n" % suite)
            out.write('const Fixture = @import("../fixture.zig").Fixture;\n\n')
            out.write("pub const fixtures: []const Fixture = blk: {\n@setEvalBranchQuota(100_000_000);\nbreak :blk &.{\n")
            out.write("".join(body))
            out.write("};\n};\n\n/// Fixtures the generator could not express.\n")
            out.write("pub const skipped: []const []const u8 = &.{\n")
            for name, why in skipped:
                out.write('    "%s", // %s\n' % (name, why))
            out.write("};\n")
        print("%s: %d generated, %d skipped" % (suite, len(body), len(skipped)))


if __name__ == "__main__":
    main()
