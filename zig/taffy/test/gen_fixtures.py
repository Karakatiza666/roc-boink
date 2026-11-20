#!/usr/bin/env python3
"""Turn Taffy's XML layout fixtures into Zig data for test/fixtures.zig.

Usage: python3 -I test/gen_fixtures.py <taffy checkout>/tests/xml test/generated

For each suite (block, flex, blockflex, leaf, contain, float) it writes
test/generated/<suite>.zig: a slice of `Fixture` values, each holding the nodes of one test in
pre-order (parent index, style, Ahem text, expected box). The style parsing mirrors
`build_style` in Taffy's tests/xml.rs, with a tiny CSS value parser for the value shapes the
fixtures use. Fixtures that need grid layout (milestone M4) are listed as skipped.
"""

import os
import re
import sys
import xml.etree.ElementTree as ET

SUITES = ["block", "flex", "blockflex", "leaf", "contain", "float"]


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

    if any(k.startswith("grid-") for k in a) or get("display") == "grid":
        raise Unsupported("grid")
    if get("display") is not None:
        out.append(".display = " + enum(get("display"), {"none": ".none", "flex": ".flex", "block": ".block", "flow-root": ".flow_root"}, "display"))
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
    return out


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
        style = ".{ %s }" % ", ".join(fields) if fields else ".{}"
        nodes.append(
            "    .{ .parent = %s, .style = %s, .text = %s%s, .expect = .{ %s, %s, %s, %s }, .scroll = %s },"
            % (
                "null" if parent is None else parent,
                style,
                text,
                ", .vertical = true" if vertical else "",
                num(e.get("x")), num(e.get("y")), num(e.get("width")), num(e.get("height")),
                scroll,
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
            out.write("};\n};\n\n/// Fixtures not generated (grid layout is milestone M4).\n")
            out.write("pub const skipped: []const []const u8 = &.{\n")
            for name, why in skipped:
                out.write('    "%s", // %s\n' % (name, why))
            out.write("};\n")
        print("%s: %d generated, %d skipped" % (suite, len(body), len(skipped)))


if __name__ == "__main__":
    main()
