#!/usr/bin/env python3
"""H0 (docs/BOINK_CONSOLIDATE.md 6.2): synthetic L3 apps with many places.

Writes <out>/<shape>/app.roc and <out>/<shape>/script.json for each shape:
  wide1k   50 components of 20 fields   (1,000 places), paths c7.f3
  deep1k   10 roots x 10 groups x 10    (1,000 places), paths r3.m7.f2
  wide10k  500 components of 20 fields  (10,000 places)
Every app also has `rows`, a list of 10 items (paths rows, rows[].n).
Each place is one text hole in `scope("fJ", ...)` under `scope("cI", focus(lens, comp))`
(the component pattern of examples/stress_l3/app.roc). Its "+" button has no labels, so it
writes the scope around it (W7). The "0" button of a component (wide) or root (deep)
writes that root field. Each row has a "+" that writes `[].n`.

script.json: 100 writes from a fixed seed (70 % field, 15 % item, 15 % root field),
each with its selector, index, written path and ideal hole calls (the holes whose
read path overlaps the written path).
Usage: gen.py <out dir> <repo root>  (the app headers point at <repo root>/packages).
"""
import json
import os
import sys

SHAPES = {
    "wide1k": ("wide", 50, 20),
    "deep1k": ("deep", 10, 10),
    "wide10k": ("wide", 500, 20),
    "tiny": ("wide", 2, 3),  # a smoke test of the generator and the driver
}
ROWS = 10
SEED = 7


def rnd_gen(seed):
    s = seed
    while True:
        s = (s * 1103515245 + 12345) & 0x7FFFFFFF
        yield s >> 8  # the low bits of this generator have short periods


def header(rel):
    return f'''app [Model, init!, view] {{
	core: "{rel}/packages/core/main.roc",
	html: "{rel}/packages/html/main.roc",
	pf: platform "{rel}/platforms/web/main.roc",
}}

import html.Html exposing [class, each, el, focus, on_click, scope, text, text_of]
import core.View
import core.Ctx
import core.Lens

Row : {{ id : U64, n : I64 }}

rows_lens : Lens.Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| {{ ..m, rows: f(m.rows) }})

row : View(Row)
row = el("li", [], [scope("[].n", text_of(|r| r.n.to_str())), el("button", [class("r"), on_click(|r| {{ ..r, n: r.n + 1 }}).writes("[].n")], [text("+")])])

rows_view : View(Model)
rows_view = scope("rows", el("ul", [], [each(rows_lens, |r| r.id.to_str(), row)]))
'''


def rec_type(prefix, n, t):
    return "{ " + ", ".join(f"{prefix}{i} : {t}" for i in range(n)) + " }"


def rec_val(prefix, n, v):
    return "{ " + ", ".join(f"{prefix}{i}: {v}" for i in range(n)) + " }"


def field_views(var, prefix, n):
    # One place: a text hole and its "+" button in the scope of the field.
    return [
        f'\t\tscope("{prefix}{j}", el("span", [], [text_of(|{var}| {var}.{prefix}{j}.to_str()), '
        f'el("button", [class("f"), on_click(|{var}| {{ ..{var}, {prefix}{j}: {var}.{prefix}{j} + 1 }})], [text("+")])])),'
        for j in range(n)
    ]


def focus_views(prefix, n, child):
    return [
        f'\t\tscope("{prefix}{i}", focus(Lens.new(|m| m.{prefix}{i}, |m, f| {{ ..m, {prefix}{i}: f(m.{prefix}{i}) }}), {child})),'
        for i in range(n)
    ]


def gen_wide(rel, comps, fields):
    src = header(rel)
    src += f"\nComp : {rec_type('f', fields, 'I64')}\n"
    src += f"\nModel : {{ rows : List(Row), {rec_type('c', comps, 'Comp')[2:-2]} }}\n"
    src += f"\nzero : Comp\nzero = {rec_val('f', fields, '0')}\n"
    src += "\ninit! : Str, Ctx(Model) => Model\n"
    src += f"init! = |_flags, _ctx| {{ rows: [{', '.join(str(i) for i in range(ROWS))}].map(|id| {{ id, n: 0 }}), {rec_val('c', comps, 'zero')[2:-2]} }}\n"
    src += "\n# A component: one place per field, and \"0\", which writes the component (its scope).\n"
    src += "comp : View(Comp)\ncomp = el(\n\t\"div\",\n\t[],\n\t[\n"
    src += "\n".join(field_views("c", "f", fields)) + "\n"
    src += '\t\tel("button", [class("z"), on_click(|c| { ..zero, f0: c.f0 + 1 })], [text("0")]),\n\t],\n)\n'
    src += "\nview : View(Model)\nview = el(\n\t\"div\",\n\t[],\n\t[\n\t\trows_view,\n"
    src += "\n".join(focus_views("c", comps, "comp")) + "\n\t],\n)\n"
    places = [f"c{i}.f{j}" for i in range(comps) for j in range(fields)]
    roots = [f"c{i}" for i in range(comps)]
    return src, places, roots


def gen_deep(rel, roots_n, mids, leaves):
    src = header(rel)
    src += f"\nLeaf : {rec_type('f', leaves, 'I64')}\n"
    src += f"\nMid : {rec_type('m', mids, 'Leaf')}\n"
    src += f"\nModel : {{ rows : List(Row), {rec_type('r', roots_n, 'Mid')[2:-2]} }}\n"
    src += f"\nleaf0 : Leaf\nleaf0 = {rec_val('f', leaves, '0')}\n"
    src += f"\nmid0 : Mid\nmid0 = {rec_val('m', mids, 'leaf0')}\n"
    src += "\ninit! : Str, Ctx(Model) => Model\n"
    src += f"init! = |_flags, _ctx| {{ rows: [{', '.join(str(i) for i in range(ROWS))}].map(|id| {{ id, n: 0 }}), {rec_val('r', roots_n, 'mid0')[2:-2]} }}\n"
    src += "\nleaf : View(Leaf)\nleaf = el(\n\t\"div\",\n\t[],\n\t[\n"
    src += "\n".join(field_views("l", "f", leaves)) + "\n\t],\n)\n"
    src += "\n# A root: its groups, and \"0\", which writes the root (its scope).\n"
    src += "mid : View(Mid)\nmid = el(\n\t\"div\",\n\t[],\n\t[\n"
    src += "\n".join(focus_views("m", mids, "leaf")).replace("|m| m.m", "|g| g.m").replace("|m, f| { ..m, m", "|g, f| { ..g, m").replace("f(m.m", "f(g.m") + "\n"
    src += '\t\tel("button", [class("z"), on_click(|g| { ..mid0, m0: { ..leaf0, f0: g.m0.f0 + 1 } })], [text("0")]),\n\t],\n)\n'
    src += "\nview : View(Model)\nview = el(\n\t\"div\",\n\t[],\n\t[\n\t\trows_view,\n"
    src += "\n".join(focus_views("r", roots_n, "mid")) + "\n\t],\n)\n"
    places = [f"r{i}.m{k}.f{j}" for i in range(roots_n) for k in range(mids) for j in range(leaves)]
    roots = [f"r{i}" for i in range(roots_n)]
    return src, places, roots


def overlaps(a, b):
    # One path is a prefix of the other at a segment boundary.
    s, t = (a, b) if len(a) <= len(b) else (b, a)
    return t == s or t.startswith(s + ".") or t.startswith(s + "[")


def script(places, roots):
    r = rnd_gen(SEED)
    steps = []
    for _ in range(100):
        kind = next(r) % 100
        if kind < 70:
            k = next(r) % len(places)
            steps.append({"kind": "field", "sel": "button.f", "k": k, "path": places[k], "ideal": 1})
        elif kind < 85:
            k = next(r) % ROWS
            steps.append({"kind": "item", "sel": "button.r", "k": k, "path": "rows[].n", "ideal": 1})
        else:
            k = next(r) % len(roots)
            ideal = sum(1 for p in places if overlaps(p, roots[k]))
            steps.append({"kind": "root", "sel": "button.z", "k": k, "path": roots[k], "ideal": ideal})
    return steps


def main():
    out, root = sys.argv[1], sys.argv[2]
    only = sys.argv[3:] or list(SHAPES)
    for name in only:
        shape, a, b = SHAPES[name]
        d = os.path.join(out, name)
        os.makedirs(d, exist_ok=True)
        rel = os.path.relpath(root, d)
        src, places, roots = gen_wide(rel, a, b) if shape == "wide" else gen_deep(rel, a, b, b)
        with open(os.path.join(d, "app.roc"), "w") as f:
            f.write(src)
        meta = {"shape": name, "places": len(places), "rows": ROWS, "roots": roots, "paths": places, "steps": script(places, roots)}
        with open(os.path.join(d, "script.json"), "w") as f:
            json.dump(meta, f)
        print(f"{name}: {len(places)} places, {len(src)} B of Roc")


main()
