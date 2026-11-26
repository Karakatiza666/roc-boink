#!/usr/bin/env python3
"""H0 analysis: per shape, the measured hole calls (drive.mjs) against the ideal, and two
models of the read bits, each applied to the same 100 writes:
  today   hostlib/engine/compile.zig `pathSet` and `maskOf` before H1 (326d8c4): one table of 63 paths
          (read and write paths, in compile order); a read path past it gets bit 63 (or a
          lost bit while fewer than 63 read bits were given); a write path past it is all;
          every write mask has bit 63.
  hlite   docs/BOINK_CONSOLIDATE.md 5.1, H-lite = H1 + H1b (12.1): an uncapped write
          table (H1); 63 read bits, the root fields first, then the read paths in compile
          order; a later read path gets the bit of its nearest kept prefix, or bit 63,
          which a write sets only when it overlaps such a path (H1b, not built).
The today model must give the measured calls of the tree before H1 (a check of the
model). The hlite numbers are not the H1 estimate: H1 alone (built) keeps today's 63
read bits and only makes no write all, which gives 93,940 (wide1k) and 94,041 (deep1k),
BOINK_CONSOLIDATE 12.8 and 12.9. Region bits: 0 extra by design (each region here has 1 to
11 read paths, at most 63).
Usage: analyze.py <script.json> <drive output .jsonl line file>
"""
import json
import statistics
import sys

ALL = "ALL"


def overlaps(a, b):
    s, t = (a, b) if len(a) <= len(b) else (b, a)
    return t == s or t.startswith(s + ".") or t.startswith(s + "[")


def compile_order(meta):
    """(path, read) requests in the compile order of the app: the each's keys `rows`,
    the item template (`rows[].n` read and write: it compiles when the each mounts, before
    the rest of the root template; the probe's kept and bit 63 counts agree), then per
    place its hole and its button, then the root button of its component or root."""
    reqs = [("rows", True), ("rows[].n", True), ("rows[].n", False)]
    roots = meta["roots"]
    per_root = len(meta["paths"]) // len(roots)
    for i, r in enumerate(roots):
        for p in meta["paths"][i * per_root:(i + 1) * per_root]:
            reqs += [(p, True), (p, False)]
        reqs.append((r, False))
    return reqs


def holes(meta):
    """Read path of each hole: the keys hole, the places, the 10 row holes."""
    return ["rows"] + meta["paths"] + ["rows[].n"] * meta["rows"]


def today(meta):
    path, bit, nread = [], {}, 0
    deps = {}
    writes = {}
    for s, read in compile_order(meta):
        k = path.index(s) if s in path else len(path)
        if k == len(path) and k < 63:
            path.append(s)
        if not read:
            writes[s] = k if k < 63 else ALL
            continue
        if k < 63 and s in bit:
            deps[s] = bit[s]
            continue
        bt = min(nread, 63)
        nread += 1
        if k < 63:
            bit[s] = bt
        deps.setdefault(s, bt)
    def mask(w):
        k = writes[w]
        if k == ALL:
            return ALL
        p = path[k]
        return {63} | {b for r, b in bit.items() if overlaps(p, r)}
    info = {"readPaths": len({p for p in holes(meta)}), "bit63": sum(1 for p in set(holes(meta)) if deps[p] == 63), "nread": nread, "writesAll": sum(1 for w in writes.values() if w == ALL)}
    return deps, mask, info


def hlite(meta):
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
    def mask(w):
        m = {b for q, b in kept.items() if overlaps(w, q)}
        if any(overlaps(w, o) for o in over):
            m.add(63)
        return m
    info = {"bit63": len(over), "kept": len(kept)}
    return deps, mask, info


def calls(meta, deps, mask, step):
    # An item write calls its own row's hole, and the holes outside the list whose bits
    # its mask has (the other rows are skipped; the keys hole too: the label keeps the list).
    m = mask(step["path"])
    hs = holes(meta)
    if step["kind"] == "item":
        out = meta["paths"]
        return 1 + (len(out) if m == ALL else sum(1 for h in out if deps[h] in m))
    if m == ALL:
        return len(hs)
    return sum(1 for h in hs if deps[h] in m)


def stats(xs):
    return {"total": sum(xs), "min": min(xs), "median": statistics.median(xs), "max": max(xs)}


def main():
    meta = json.load(open(sys.argv[1]))
    run = json.loads(open(sys.argv[2]).read().strip().splitlines()[-1]) if len(sys.argv) > 2 else None
    steps = meta["steps"]
    ideal = [s["ideal"] for s in steps]
    td, tm, tinfo = today(meta)
    hd, hm, hinfo = hlite(meta)
    model_today = [calls(meta, td, tm, s) for s in steps]
    model_hlite = [calls(meta, hd, hm, s) for s in steps]
    out = {"shape": meta["shape"], "places": meta["places"], "ideal": sum(ideal), "kinds": {k: sum(1 for s in steps if s["kind"] == k) for k in ("field", "item", "root")}}
    if run:
        per = run["per"]
        out["measured"] = stats(per)
        out["measured_extra"] = sum(per) - sum(ideal)
        out["model_today_matches"] = per == model_today
        if per != model_today:
            out["first_mismatch"] = next((i, steps[i], per[i], model_today[i]) for i in range(len(per)) if per[i] != model_today[i])
        out["load_calls"] = run.get("loadCalls")
        out["probe"] = run.get("probe")
        out["law"] = run.get("law")
        out["errors"] = run.get("errors")
    out["model_today"] = stats(model_today) | tinfo
    out["model_today_extra"] = sum(model_today) - sum(ideal)
    out["hlite"] = stats(model_hlite) | hinfo
    out["hlite_extra"] = sum(model_hlite) - sum(ideal)
    out["hlite_extra_pct"] = round(100 * (sum(model_hlite) - sum(ideal)) / sum(model_hlite), 1)
    # Sums per kind of write: ideal, today (measured, else the model), H-lite.
    got = run["per"] if run else model_today
    out["by_kind"] = {k: [sum(x[i] for i in range(len(steps)) if steps[i]["kind"] == k) for x in (ideal, got, model_hlite)] for k in ("field", "item", "root")}
    print(json.dumps(out))


main()
