#!/usr/bin/env python3
"""H3 design (docs/BOINK_CONSOLIDATE.md section 12): models of the read bits on the H0
shapes, each applied to the 100 writes of experiments/h0-places (script.json):
  today    as experiments/h0-places/analyze.py (check: must give 99,699 / 99,751)
  h1w      H1 step 1: write sets uncapped (a set id; never "all"), reads as today
           (63 read bits in compile order, a later read path gets bit 63; every write
           mask has bit 63)
  h1w63    h1w, but bit 63 is in a write mask only when the write overlaps a read
           path past the 63 bits (bit 62 is the "always" bit of unlabelled holes)
  hlite    analyze.py's H-lite (root fields first, nearest kept prefix): 9.13 numbers
  pages    H3: read pages of 63 local bits, filled in compile order (any template);
           a hole keeps (page, local mask); the mask of a page is made from the write
           set at the first visit of the refresh
  scopes   the 5.1 form: one region per (template, innermost label scope), for the
           cost compare only (its calls are the same as pages)
Out: one JSON line per shape: totals, extra, and for pages and scopes the regions,
the overlap compares per write, and the engine bytes of the read tables.
Usage: model.py <script.json>...
"""
import functools
import json
import sys

ALL = "ALL"


def overlaps(a, b):
    s, t = (a, b) if len(a) <= len(b) else (b, a)
    return t == s or t.startswith(s + ".") or t.startswith(s + "[")


def keeps_list(w, r):
    # W6: an item path keeps the list it is under (rows[].n keeps rows).
    return w.startswith(r + "[")


def compile_order(meta):
    reqs = [("rows", True), ("rows[].n", True), ("rows[].n", False)]
    roots = meta["roots"]
    per_root = len(meta["paths"]) // len(roots)
    for i, r in enumerate(roots):
        for p in meta["paths"][i * per_root:(i + 1) * per_root]:
            reqs += [(p, True), (p, False)]
        reqs.append((r, False))
    return reqs


def holes(meta):
    return ["rows"] + meta["paths"] + ["rows[].n"] * meta["rows"]


def calls_by(meta, wakes, step):
    """wakes(hole_path, write_path, keys) -> bool. An item write calls its own row and
    the outside holes it wakes (the keys hole by the keys mask, W6)."""
    w = step["path"]
    out = meta["paths"]
    if step["kind"] == "item":
        return 1 + int(wakes("rows", w, True)) + sum(1 for h in out if wakes(h, w, False))
    return sum(1 for h in holes(meta) if wakes(h, w, h == "rows"))


def model_today(meta, uncapped_writes=False, precise63=False):
    path, bit, nread, writes, deps = [], {}, 0, {}, {}
    for s, read in compile_order(meta):
        k = path.index(s) if s in path else len(path)
        if k == len(path) and (k < 63 or uncapped_writes):
            path.append(s)
        if not read:
            writes[s] = k if (k < 63 or uncapped_writes) else ALL
            continue
        if s in bit:
            deps[s] = bit[s]
            continue
        bt = min(nread, 63)
        nread += 1
        if k < 63 or uncapped_writes:
            bit[s] = bt
        deps.setdefault(s, bt)
    over = [r for r, b in bit.items() if b == 63]

    @functools.lru_cache(maxsize=None)
    def mask(w, keys):
        if writes[w] == ALL:
            return ALL
        m = {b for r, b in bit.items() if b < 63 and overlaps(w, r) and not (keys and keeps_list(w, r))}
        if not precise63 or any(overlaps(w, o) for o in over):
            m.add(63)
        return frozenset(m)

    def wakes(h, w, keys):
        m = mask(w, keys)
        return m == ALL or deps[h] in m
    return wakes


def model_hlite(meta):
    reads = []
    for s, read in compile_order(meta):
        if read and s not in reads:
            reads.append(s)
    roots = []
    for s in reads:
        r = s.split(".")[0].split("[")[0]
        if r not in roots:
            roots.append(r)
    kept = {}
    for s in roots + reads:
        if len(kept) < 63 and s not in kept:
            kept[s] = len(kept)
    deps, over = {}, []
    for s in reads:
        best = None
        for q, b in kept.items():
            if (s == q or s.startswith(q + ".") or s.startswith(q + "[")) and (best is None or len(q) > len(best[0])):
                best = (q, b)
        deps[s] = best[1] if best else 63
        if not best:
            over.append(s)

    @functools.lru_cache(maxsize=None)
    def mask(w, keys):
        m = {b for q, b in kept.items() if overlaps(w, q) and not (keys and keeps_list(w, q))}
        if any(overlaps(w, o) for o in over):
            m.add(63)
        return frozenset(m)

    def wakes(h, w, keys):
        return deps[h] in mask(w, keys)
    return wakes


def model_pages(meta, cap=63):
    """Pages in compile order: each read set takes local bits in the current page; a
    full page opens the next. Returns wakes, the pages (lists of paths) and the page of
    each hole path."""
    pages, page_of, local = [[]], {}, {}
    for s, read in compile_order(meta):
        if not read:
            continue
        cur = pages[-1]
        if s not in cur and len(cur) == cap:
            pages.append([])
            cur = pages[-1]
        if s not in cur:
            cur.append(s)
        page_of[s] = len(pages) - 1
        local[s] = cur.index(s)

    @functools.lru_cache(maxsize=None)
    def mask(pg, w, keys):
        return frozenset(i for i, r in enumerate(pages[pg]) if overlaps(w, r) and not (keys and keeps_list(w, r)))

    def wakes(h, w, keys):
        return local[h] in mask(page_of[h], w, keys)
    return wakes, pages


def model_scopes(meta):
    """One region per (template, innermost label scope): here each place's scope
    (c7.f3) in the root template, `rows` (keys) in the root and `rows[].n` in the item."""
    regions = [["rows"], ["rows[].n"]] + [[p] for p in meta["paths"]]
    return regions


PAGE_B = 56   # Page header (12 section): off, n, seen, wset, wpaths, mask, kmask, eset, emask
PATH_B = 4    # a local bit: its path id (u32)
REGION_5_1_B = 252 + 28  # 5.1 estimate per region


def main():
    for f in sys.argv[1:]:
        meta = json.load(open(f))
        steps = meta["steps"]
        ideal = sum(s["ideal"] for s in steps)
        out = {"shape": meta["shape"], "ideal": ideal}
        for name, wk in (("today", model_today(meta)), ("h1w", model_today(meta, True)),
                         ("h1w63", model_today(meta, True, True)), ("hlite", model_hlite(meta))):
            per = [calls_by(meta, wk, s) for s in steps]
            out[name] = {"total": sum(per), "extra": sum(per) - ideal,
                         "extra_pct": round(100 * (sum(per) - ideal) / sum(per), 1),
                         "per_write_max": max(per)}
        wk, pages = model_pages(meta)
        per = [calls_by(meta, wk, s) for s in steps]
        nloc = sum(len(p) for p in pages)
        out["pages"] = {"total": sum(per), "extra": sum(per) - ideal, "regions": len(pages),
                        "local_bits": nloc, "compares_per_write": nloc,
                        "table_bytes": len(pages) * PAGE_B + nloc * PATH_B}
        regs = model_scopes(meta)
        nreg = sum(len(r) for r in regs)
        out["scopes"] = {"regions": len(regs), "compares_per_write": nreg,
                         "table_bytes_5_1": len(regs) * REGION_5_1_B,
                         "table_bytes_flat": len(regs) * PAGE_B + nreg * PATH_B}
        print(json.dumps(out))


main()
