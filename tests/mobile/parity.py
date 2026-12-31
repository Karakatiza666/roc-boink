"""The mobile parity spine (experiments/skip-cross-compile PLAN.md P1): `zig build mobile-parity`.

Usage:
  parity.py freeze [HEADER ENGINE_H WIRE_JSON LOCK ZON | --update]
      --update (run in the repo root) refreshes the one line of wire.lock, then checks
      the header lock, the vectors through the reference decoder, the vectors against
      packages/mobile/boink.zon, the contrast of the default palette
  parity.py run CASE_DIR EXE STEPS TRANSCRIPT HEADER WIRE_JSON TARGET UPDATE
      run EXE (an app on the Android recording sink) with BOINK_CORPUS, compare its
      transcript with TRANSCRIPT and its corpus (turns.bin, intents.txt) byte for byte with
      CASE_DIR, replay the corpus, compare state.jsonl and manifest.json; UPDATE=1 writes
      them (TARGET android only)
  parity.py mutants WIRE_JSON CASE_DIR=TRANSCRIPT...
      each mutant of each golden corpus must fail the replay

The replay is the reference applier: an Android or iOS applier reads the same files and
must make the same state.jsonl and the same dispatches. Formats: packages/mobile/boink_mobile.h.
"""
import hashlib
import json
import math
import os
import re
import struct
import subprocess
import sys
import tempfile

NONE = 0xFFFFFFFF
TEMPLATE, PROTO, ATTRDEF, HANDLER, SLOT, CLONE, TEXT, ATTR, PROP, BOOL, STYLE, SUB, UNSUB, MOVE, REMOVE, INTRO, LEAVE, REVIVE, FLIP = range(1, 20)
# LAZY (20) is the wire v1 extension of WN8: a lazy each was refreshed. An old corpus has none.
LAZY = 20
TIMER, TIMER_CANCEL = 32, 33
ELEMENT, TEXTP, HOLE_TEXT, ANCHOR, SUBP = range(5)
STATIC, HOLE_ATTR, HOLE_PROP, HOLE_BOOL, HOLE_STYLE = range(10, 15)
VERB_EVENTS = {"click": {"click", "submit"}, "fill": {"input"}, "type": {"input"}, "toggle": {"change"}, "choose": {"change"}, "submit": {"submit"}}
PALETTE_ORDER = ["primary", "on-primary", "surface", "on-surface", "secondary", "error", "outline"]


class Bad(Exception):
    pass


def need(ok, why):
    if not ok:
        raise Bad(why)


# ---------------------------------------------------------------- the wire decoder (vectors)

def number(w):
    need(re.fullmatch(r"[0-9]+", w) is not None, "not a number")
    need(w == "0" or w[0] != "0", "leading zero")
    need(int(w) <= 0xFFFFFFFF, "number over 4294967295")
    return int(w)


def hex_color(w):
    need(re.fullmatch(r"#[0-9a-f]{6}", w) is not None, "not a color")
    return w


def decode(wire, tag, attr, w):
    """The value of attribute `attr` of `tag` with wire text `w`, or Bad."""
    el = {e["tag"]: e for e in wire["elements"]}
    need(tag in el, "not a tag")
    if attr in wire["anim"]["attrs"]:
        return w
    need(attr in el[tag]["attrs"] or attr in wire["globals"], "attribute not on tag")
    g = wire["groups"]
    if attr in ("width", "height"):
        if w in ("wrap", "fill"):
            return w
        for p in ("fixed", "min", "max"):
            if w.startswith(p + ":"):
                return {p: number(w[len(p) + 1:])}
        raise Bad("not a length")
    if attr in ("spacing", "radius"):
        return number(w)
    if attr == "padding":
        parts = w.split(" ")
        need(len(parts) == 4, "padding is four numbers")
        return dict(zip(("start", "top", "end", "bottom"), map(number, parts)))
    if attr == "align":
        if tag == "row":
            need(w in g["VALIGN"], "not a vertical alignment")
        else:
            need(w in g["HALIGN"], "not a horizontal alignment")
        return w
    if attr in ("color", "compose-ripple-color"):
        return w if w in g["COLOR"] else {"hex": hex_color(w)}
    if attr == "anchor":
        need(w in g["ANCHOR"], "not an anchor")
        return w
    if attr == "fill":
        if len(w) != 9:
            return w if w in g["COLOR"] else {"hex": hex_color(w)}
        need(re.fullmatch(r"#[0-9a-f]{8}", w) is not None, "not a color")
        return {"hex": w[:7], "alpha": int(w[7:], 16)}
    if attr == "palette":
        out, last = {}, -1
        for entry in (w.split(";") if w else []):
            tok, eq, val = entry.partition("=")
            need(eq == "=", "not a palette entry")
            need(tok in PALETTE_ORDER, "not a palette token")
            need(PALETTE_ORDER.index(tok) > last, "palette tokens out of order")
            last = PALETTE_ORDER.index(tok)
            light, slash, dark = val.partition("/")
            out[tok] = {"light": hex_color(light), "dark": hex_color(dark if slash else light)}
        return out
    if attr == "text-style":
        need(w in g["STYLE"], "not a text style")
        return w
    if attr == "variant":
        need(w in g["VARIANT"], "not a button variant")
        return w
    if attr == "keyboard":
        need(w in g["KEYBOARD"], "not a keyboard")
        return w
    if attr == "autofill":
        need(w in g["AUTOFILL"], "not an autofill hint")
        return w
    if attr == "lines":
        return number(w)
    if attr == "data-control":
        need(number(w) < 32, "not a virtual button")
        return number(w)
    if attr in ("enabled", "checked"):
        need(w in g["BOOL"], "not true or false")
        return w == "true"
    if attr == "pose":
        need(w == "" or w.startswith("pose "), "not a pose")
        return w
    if attr == "size":
        need(w in g["BARSIZE"], "not a bar size")
        return w
    if attr == "present":
        need(w in g["PRESENT"], "not a presentation")
        return w
    if attr == "role":
        need(w in g["ROLE"], "not a button role")
        return w
    if attr in ("submit", "indeterminate", "hidden", "selected", "secure"):
        need(w == "", f"{attr} has no value")
        return True
    if attr == "choices":
        need("\r" not in w, "a title has a CR")
        return w.split("\n") if w else []
    return w


def finite(w):
    """The number of a `value` or a `max` of a progress, or None."""
    if re.fullmatch(r"-?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?", w) is None or math.isinf(float(w)):
        return None
    return float(w)


def fraction(value, most):
    """The part of a progress bar that is drawn, 0 to 1 (None: the attribute is not given)."""
    v, m = finite("0" if value is None else value), finite("100" if most is None else most)
    return min(v / m, 1.0) if v is not None and m is not None and v > 0 and m > 0 else 0.0


def slider(value, least, most, step):
    """The text a slider sends for the drawn value of `value` (the rules of boink_mobile.h)."""
    def num(w, default):
        n = None if w is None else finite(w)
        return default if n is None else n
    lo = num(least, 0.0)
    hi = max(num(most, 100.0), lo)
    st = num(step, 1.0)
    v = min(max(num(value, lo), lo), hi)
    if st > 0:
        v = lo + math.floor((v - lo) / st + 0.5) * st
        if v > hi + st * 1e-9:
            v -= st
    def places(n):
        t = f"{n:.10f}".rstrip("0")
        return len(t) - t.index(".") - 1
    d = max(places(st), places(lo)) if st > 0 else 10
    t = f"{v:.{d}f}"
    t = t.rstrip("0").rstrip(".") if "." in t else t
    return "0" if t == "-0" else t


def luminance(h):
    def ch(v):
        v /= 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (int(h[i:i + 2], 16) for i in (1, 3, 5))
    return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)


def contrast(a, b):
    x, y = sorted((luminance(a), luminance(b)), reverse=True)
    return (x + 0.05) / (y + 0.05)


def header_version(path):
    m = re.search(r"#define BOINK_MOBILE_WIRE_VERSION (\d+)u", open(path, encoding="utf-8").read())
    need(m is not None, f"{path}: no BOINK_MOBILE_WIRE_VERSION")
    return int(m.group(1))


def declarations(text):
    """A C header without comments and with whitespace collapsed: its declarations only."""
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", " ", text)
    return " ".join(text.split())


def sha(b):
    return hashlib.sha256(b).hexdigest()


def freeze(header, engine_h, wire_path, lock, zon, update=False):
    errors = []
    version = header_version(header)
    wire = json.load(open(wire_path, encoding="utf-8"))
    if wire["version"] != version:
        errors.append(f"{wire_path}: version {wire['version']}, the header has {version}")
    # The lock: one line, the version and the hashes of the three frozen files.
    got = [sha(declarations(open(engine_h, encoding="utf-8").read()).encode()), sha(open(header, "rb").read()), sha(open(wire_path, "rb").read())]
    fresh = f"{version} {' '.join(got)}"
    cmd = "python3 -I tests/mobile/parity.py freeze --update"
    if update:
        keep = [l for l in open(lock, encoding="utf-8") if l.startswith("#")]
        open(lock, "w", encoding="utf-8").write("".join(keep) + fresh + "\n")
        print(f"mobile-parity: {lock} refreshed for wire v{version}")
    rows = [l.split() for l in open(lock, encoding="utf-8") if l.strip() and not l.startswith("#")]
    names = ["boink_engine.h (declarations)", "boink_mobile.h", os.path.basename(wire_path)]
    if len(rows) != 1 or rows[0][0] != str(version):
        errors.append(f"{lock}: it must have one line, for wire version {version}; run `{cmd}`")
    else:
        for name, want, have in zip(names, rows[0][1:], got):
            if want != have:
                errors.append(f"{lock}: {name} changed under wire version {version} (lock {want[:12]}, now {have[:12]}); the lock is stale, run `{cmd}` and commit it")
    # The vectors through the reference decoder.
    for k, v in enumerate(wire["vectors"]):
        try:
            value = decode(wire, v["tag"], v["attr"], v["wire"])
            if "error" in v:
                errors.append(f"vector {k} ({v['tag']} {v['attr']} {v['wire']!r}): decoded, but the vector is the error {v['error']!r}")
            elif value != v["value"]:
                errors.append(f"vector {k} ({v['tag']} {v['attr']} {v['wire']!r}): {value!r}, the vector has {v['value']!r}")
        except Bad as e:
            if str(e) != v.get("error"):
                errors.append(f"vector {k} ({v['tag']} {v['attr']} {v['wire']!r}): error {e}, the vector has {v.get('error', v.get('value'))!r}")
    for k, v in enumerate(wire["progress"]):
        if round(fraction(v["value"], v["max"]) * 1000) != v["permille"]:
            errors.append(f"progress {k} ({v['value']!r} of {v['max']!r}): {fraction(v['value'], v['max'])}, the table has {v['permille']} / 1000")
    for k, v in enumerate(wire["slider"]):
        got = slider(v["value"], v["min"], v["max"], v["step"])
        if got != v["sent"]:
            errors.append(f"slider {k} ({v}): sends {got!r}, the table has {v['sent']!r}")
    # Each word group has a valid and an invalid vector of each attribute.
    seen = {(v["attr"], "error" in v) for v in wire["vectors"]}
    for e in wire["elements"]:
        for a in e["attrs"] + wire["globals"]:
            if (a, False) not in seen:
                errors.append(f"no valid vector of attribute {a}")
    # The groups and the elements against each other and against boink.zon.
    els = wire["elements"]
    g = wire["groups"]
    if g["TAG"] != [e["tag"] for e in els]:
        errors.append("groups.TAG is not the tags of elements")
    attrs = list(wire["globals"]) + [a for e in els for a in e["attrs"]]
    if sorted(set(g["ATTR"])) != sorted(set(attrs)):
        errors.append("groups.ATTR is not the attributes of elements and globals")
    if sorted(g["EVENT"]) != sorted({x for e in els for x in e["events"]}):
        errors.append("groups.EVENT is not the events of elements")
    z = open(zon, encoding="utf-8").read()
    zel = dict(re.findall(r'\.\{ \.name = "([\w-]+)", \.attrs = \.\{([^}]*)\}', z))
    for e in els:
        za = [a for a in re.findall(r'"([\w-]+)"', zel.get(e["tag"], "")) if a not in wire["compile_only"]]
        if za != e["attrs"]:
            errors.append(f"element {e['tag']}: attributes {e['attrs']}, boink.zon has {za}")
    if set(zel) != set(g["TAG"]):
        errors.append(f"tags: boink.zon has {sorted(zel)}")
    zev = re.findall(r'"([\w-]+)"', re.search(r"\.events = \.\{([^}]*)\}", z).group(1))
    if zev != g["EVENT"]:
        errors.append(f"events: boink.zon has {zev}")
    zglob = re.findall(r'"([\w-]+)"', re.search(r"\.attributes = \.\{([^}]*)\}", z).group(1))
    if zglob != wire["globals"]:
        errors.append(f"globals: boink.zon has {zglob}")
    for group, attr in (("LENGTH", "width"), ("COLOR", "color"), ("COLOR", "fill"), ("ANCHOR", "anchor"), ("STYLE", "text-style"), ("VARIANT", "variant"), ("BARSIZE", "size"), ("PRESENT", "present"), ("ROLE", "role"), ("KEYBOARD", "keyboard"), ("AUTOFILL", "autofill"), ("BOOL", "enabled")):
        m = re.search(r'\.name = "' + attr + r'",[^\n]*\.words = \.\{ ([^}]*) \}', z)
        words = re.findall(r'"([^"]*)"', m.group(1)) if m else []
        if not set(words) <= set(g[group]):
            errors.append(f"boink.zon words of {attr} {words} not in group {group}")
    # The default palette: all seven tokens, in order; each foreground readable on its ground.
    pal = {p["token"]: p for p in wire["palette"]}
    if [p["token"] for p in wire["palette"]] != PALETTE_ORDER:
        errors.append("palette: not the seven tokens in order")
    for p in wire["palette"]:
        for mode in ("light", "dark"):
            try:
                hex_color(p[mode])
            except Bad:
                errors.append(f"palette {p['token']} {mode}: {p[mode]!r} is not #rrggbb")
    if not errors:
        for fg, bg, least in (("on-primary", "primary", 4.5), ("on-surface", "surface", 4.5), ("primary", "surface", 3.0), ("secondary", "surface", 3.0), ("error", "surface", 3.0), ("outline", "surface", 3.0)):
            for mode in ("light", "dark"):
                c = contrast(pal[fg][mode], pal[bg][mode])
                if c < least:
                    errors.append(f"palette {mode}: {fg} on {bg} has contrast {c:.2f}, less than {least}")
    for e in errors:
        print(f"mobile-parity: {e}")
    if errors:
        return 1
    print(f"mobile-parity: wire v{version} frozen: lock, {len(wire['vectors'])} vectors, {len(els)} tags, palette ok")
    return 0


# ---------------------------------------------------------------- the reference applier

# A record: code, a, b, c, d, s1_off, s1_len, s2_off, s2_len, pad (uint32_t), then the
# 64-bit block handle (CLONE, SUB, UNSUB, LEAVE, REVIVE, LAZY; else 0). 48 bytes, little-endian.
RECORD = struct.Struct("<10IQ")


def read_turns(data, version):
    need(len(data) >= 12 and data[:4] == b"BMOB", "turns.bin: no BMOB magic")
    v, n = struct.unpack_from("<II", data, 4)
    need(v == version, f"turns.bin: wire version {v}, the header has {version}")
    at, turns = 12, []
    for t in range(n):
        need(at + 8 <= len(data), f"turn {t}: truncated")
        count, alen = struct.unpack_from("<II", data, at)
        at += 8
        need(at + count * RECORD.size + alen <= len(data), f"turn {t}: truncated")
        recs = [RECORD.unpack_from(data, at + RECORD.size * k) for k in range(count)]
        at += count * RECORD.size
        turns.append((recs, data[at:at + alen]))
        at += alen
    need(at == len(data), f"turns.bin: {len(data) - at} bytes after the last turn")
    return turns


class Mirror:
    def __init__(self, wire):
        self.wire = wire
        self.tmpls = {}
        self.nodes = {0: {"kind": ELEMENT, "name": "window", "parent": NONE, "kids": [], "block": NONE, "tmpl": NONE, "base": 0, "attrs": [], "lazy": None}}
        self.subs, self.timers, self.leaving = {}, {}, []

    def node(self, h, why):
        need(h in self.nodes, f"{why}: no node {h}")
        return self.nodes[h]

    def apply(self, recs, arena, t):
        try:
            self.records(recs, arena, t)
        except (KeyError, IndexError, ValueError) as e:
            raise Bad(f"turn {t}: malformed batch ({type(e).__name__} {e})")

    def records(self, recs, arena, t):
        def s(off, ln, k):
            need(off + ln <= len(arena), f"turn {t} record {k}: string out of the arena")
            try:
                return arena[off:off + ln].decode("utf-8")
            except UnicodeDecodeError:
                raise Bad(f"turn {t} record {k}: string is not UTF-8")
        k = 0
        while k < len(recs):
            code, a, b, c, d, s1o, s1l, s2o, s2l, pad, blk = recs[k]
            where = f"turn {t} record {k}"
            need(pad == 0, f"{where}: pad {pad}")
            need(blk == 0 or code in (CLONE, SUB, UNSUB, LEAVE, REVIVE, LAZY), f"{where}: record code {code} with a block handle")
            s1, s2 = s(s1o, s1l, k), s(s2o, s2l, k)
            k += 1
            if code == TEMPLATE:
                protos = []
                for p in range(b):
                    need(k < len(recs) and recs[k][0] == PROTO, f"{where}: TEMPLATE {a}: PROTO {p} expected")
                    pr = recs[k]
                    kind, parent = pr[1], pr[2]
                    need(kind <= SUBP, f"{where}: proto kind {kind}")
                    need(parent == NONE or parent < p, f"{where}: proto {p} parent {parent}")
                    name = s(pr[5], pr[6], k)
                    if kind == ELEMENT:
                        need(name in self.wire["groups"]["TAG"], f"{where}: tag {name!r} is not a mobile tag")
                    k += 1
                    defs = []
                    for i in range(pr[3]):
                        need(k < len(recs) and recs[k][0] == ATTRDEF and recs[k][2] == i, f"{where}: ATTRDEF {i} of proto {p} expected")
                        ad = recs[k]
                        need(STATIC <= ad[1] <= HOLE_STYLE and ad[1] != HOLE_STYLE, f"{where}: ATTRDEF code {ad[1]}")
                        an, av = s(ad[5], ad[6], k), s(ad[7], ad[8], k)
                        if ad[1] == STATIC:
                            try:
                                decode(self.wire, name, an, av)
                            except Bad as e:
                                raise Bad(f"{where}: <{name} {an}={av!r}>: {e}")
                        defs.append([ad[1], an, av])
                        k += 1
                    protos.append({"kind": kind, "parent": parent, "name": name, "arg": s(pr[7], pr[8], k - 1 - len(defs)), "defs": defs})
                handlers = []
                for i in range(c):
                    need(k < len(recs) and recs[k][0] == HANDLER, f"{where}: HANDLER {i} expected")
                    h = recs[k]
                    need(h[1] < len(protos) and protos[h[1]]["kind"] == ELEMENT, f"{where}: HANDLER on proto {h[1]}, not an element")
                    ev = s(h[5], h[6], k)
                    need(ev in self.wire["groups"]["EVENT"], f"{where}: HANDLER event {ev!r} is not a mobile event")
                    handlers.append({"proto": h[1], "index": h[2], "mode": h[3], "event": ev})
                    k += 1
                for i in range(d):
                    need(k < len(recs) and recs[k][0] == SLOT, f"{where}: SLOT {i} expected")
                    need(recs[k][1] < len(protos) and protos[recs[k][1]]["kind"] == ANCHOR, f"{where}: SLOT on proto {recs[k][1]}, not an anchor")
                    k += 1
                # The engine gives a freed template's index to a new template (a persist or switch branch that went): the index may be defined again once no node of the old one is left.
                need(not any(n["tmpl"] == a for n in self.nodes.values()), f"{where}: TEMPLATE {a} again while its nodes live")
                self.tmpls[a] = {"protos": protos, "handlers": handlers}
            elif code == CLONE:
                need(a in self.tmpls, f"{where}: CLONE of template {a} before its TEMPLATE")
                need(blk != NONE and d == 0, f"{where}: CLONE with no block")
                for p, pr in enumerate(self.tmpls[a]["protos"]):
                    h = b + p
                    need(h not in self.nodes, f"{where}: node {h} is in use")
                    self.nodes[h] = {"kind": pr["kind"], "name": pr["name"], "parent": NONE, "kids": [], "block": blk, "tmpl": a, "base": b, "lazy": None,
                                     "attrs": [[x[1], x[2] if x[0] == STATIC else "", x[0] == STATIC, x[0]] for x in pr["defs"]]}
                    if pr["parent"] == NONE:
                        self.insert(h, c, where)
                    else:
                        self.nodes[h]["parent"] = b + pr["parent"]
                        self.nodes[b + pr["parent"]]["kids"].append(h)
            elif code == TEXT:
                n = self.node(a, where)
                need(n["kind"] in (TEXTP, HOLE_TEXT), f"{where}: TEXT on node {a}, not a text node")
                n["name"] = s2
            elif code in (ATTR, PROP, STYLE, BOOL):
                n = self.node(a, where)
                need(b < len(n["attrs"]) and n["attrs"][b][0] == s1, f"{where}: node {a} has no attribute {b} {s1!r}")
                if code == BOOL:
                    need(c in (0, 1), f"{where}: BOOL {c}")
                    n["attrs"][b][2] = c == 1
                else:
                    try:
                        decode(self.wire, n["name"], s1, s2)
                    except Bad as e:
                        raise Bad(f"{where}: <{n['name']} {s1}={s2!r}>: {e}")
                    n["attrs"][b][1], n["attrs"][b][2] = s2, True
            elif code == SUB:
                self.node(a, where)
                self.subs[(blk, c)] = [s1, s2]
            elif code == UNSUB:
                self.subs.pop((blk, c), None)
            elif code in (MOVE, REMOVE):
                p = self.node(a, where)["parent"]
                need(p != NONE, f"{where}: node {a} has no parent")
                kids = self.nodes[p]["kids"]
                need(b in kids and kids.index(b) >= kids.index(a), f"{where}: {a}..{b} is not a sibling range")
                i, j = kids.index(a), kids.index(b)
                rng = kids[i:j + 1]
                del kids[i:j + 1]
                for h in rng:
                    if code == MOVE:
                        self.insert(h, c, where)
                    else:
                        self.drop(h)
            elif code in (INTRO, FLIP):
                self.node(a, where)
            elif code == LEAVE:
                self.node(b, where)
                self.leaving.append(blk)
            elif code == REVIVE:
                need(blk in self.leaving, f"{where}: REVIVE of block {blk}, which is not leaving")
                self.leaving.remove(blk)
            elif code == LAZY:
                # block=block, b=slot, c=anchor (its parent is the list), d=len; s1="START END PIN SHIFT RANGE INITIAL OVERSCAN STRIPE".
                anchor = self.node(c, where)
                need(anchor["parent"] != NONE, f"{where}: LAZY anchor {c} has no parent")
                nums = s1.split(" ")
                need(len(nums) == 8 and all(re.fullmatch(r"-?[0-9]+", w) for w in nums), f"{where}: LAZY numbers {s1!r}")
                start, end, pin, shift, rng, initial, overscan, stripe = map(int, nums)
                need(0 <= start <= end, f"{where}: LAZY range {start} {end}")
                self.nodes[anchor["parent"]]["lazy"] = [blk, b, d, start, end, pin, shift, rng, initial, overscan, stripe]
            elif code == TIMER:
                self.timers[a] = b | c << 32
            elif code == TIMER_CANCEL:
                self.timers.pop(a, None)
            else:
                raise Bad(f"{where}: record code {code}" + (" outside a TEMPLATE" if code in (PROTO, ATTRDEF, HANDLER, SLOT) else " is not a record"))

    def insert(self, h, before, where):
        if before == NONE:
            p, at = 0, len(self.nodes[0]["kids"])
        else:
            p = self.node(before, where)["parent"]
            at = self.nodes[p]["kids"].index(before)
        self.nodes[h]["parent"] = p
        self.nodes[p]["kids"].insert(at, h)

    def drop(self, h):
        for k in self.nodes[h]["kids"]:
            self.drop(k)
        del self.nodes[h]

    def listeners(self):
        out = []
        for h, n in self.nodes.items():
            if n["tmpl"] == NONE:
                continue
            for x in self.tmpls[n["tmpl"]]["handlers"]:
                if n["base"] + x["proto"] == h:
                    out.append([n["block"], x["index"], x["event"], h])
        return sorted(out)

    def tree(self, h=0):
        n = self.nodes[h]
        attrs = {a[0]: (True if a[3] == HOLE_BOOL else a[1]) for a in n["attrs"] if a[2]}
        return [h, n["block"], n["kind"], n["name"], attrs, [self.tree(k) for k in n["kids"]]]

    def state(self, t):
        st = {"turn": t, "tree": self.tree(), "listeners": self.listeners(), "subs": sorted([b, i, k, a] for (b, i), (k, a) in self.subs.items()),
              "timers": sorted([i, ms] for i, ms in self.timers.items()), "leaving": list(self.leaving)}
        # [block, slot, len, start, end, pin, shift, range, initial, overscan, stripe] of each lazy list; the key is there only when one is.
        lazy = sorted(n["lazy"] for n in self.nodes.values() if n["lazy"] is not None)
        if lazy:
            st["lazy"] = lazy
        return st

    def dump(self, h=0, depth=0):
        """The tree as the recording sink's `dump` step prints it."""
        n = self.nodes[h]
        if n["kind"] != ELEMENT:
            return quote(n["name"])
        out = "(" + n["name"]
        for name, value, on, code in n["attrs"]:
            if on:
                out += " :" + name + ("" if code == HOLE_BOOL else " " + quote(value))
        inline = all(self.nodes[k]["kind"] != ELEMENT for k in n["kids"])
        for k in n["kids"]:
            if self.nodes[k]["kind"] in (ELEMENT, TEXTP, HOLE_TEXT):
                out += " " if inline else "\n" + "  " * (depth + 1)
                out += self.dump(k, depth + 1)
        return out + ")"


def quote(s):
    out = '"'
    for c in s.encode("utf-8"):
        out += {34: '\\"', 92: "\\\\", 10: "\\n", 9: "\\t"}.get(c, f"\\x{c:02x}" if c < 0x20 else chr(c))
    return out.encode("latin-1").decode("utf-8") + '"'


def unquote(q):
    """The bytes of a quoted intent value (boink_mobile.h: \\", \\\\, \\xNN)."""
    need(len(q) >= 2 and q[0] == '"' and q[-1] == '"', f"not a quoted value: {q}")
    out, b, i = bytearray(), q[1:-1], 0
    while i < len(b):
        if b[i] == "\\":
            if b[i + 1] == "x":
                out.append(int(b[i + 2:i + 4], 16))
                i += 4
            else:
                out += b[i + 1].encode()
                i += 2
        else:
            out += b[i].encode()
            i += 1
    return bytes(out)


def words(line):
    """The words of an intent line: bare words and one quoted value."""
    out, i = [], 0
    while i < len(line):
        if line[i] == " ":
            i += 1
        elif line[i] == '"':
            j = i + 1
            while line[j] != '"':
                j += 2 if line[j] == "\\" else 1
            out.append(line[i:j + 1])
            i = j + 1
        else:
            j = line.find(" ", i)
            j = len(line) if j < 0 else j
            out.append(line[i:j])
            i = j
    return out


def sink_dumps(transcript):
    """The tree of each `dump` step of a sink transcript, in order."""
    dumps, cur = [], None
    for line in transcript.split("\n"):
        if line.startswith("> "):
            if cur is not None:
                dumps.append("\n".join(cur))
            cur = [] if line == "> dump" else None
        elif cur is not None:
            cur.append(line)
    if cur is not None:
        dumps.append("\n".join(cur).rstrip("\n"))
    return dumps


def replay(wire, version, turns_bin, intents, transcript):
    """The states after each turn; Bad when the corpus does not replay."""
    turns = read_turns(turns_bin, version)
    m, states, done, verb = Mirror(wire), [], 0, ""
    dumps = sink_dumps(transcript)
    blocks = {}

    def upto(t):
        nonlocal done
        need(t <= len(turns), f"intent at turn {t}, only {len(turns)} turns")
        while done < t:
            m.apply(*turns[done], done)
            states.append(m.state(done))
            done += 1
    for ln, line in enumerate(intents.split("\n"), 1):
        if not line:
            continue
        w = words(line)
        t, what = int(w[0]), w[1]
        upto(t)
        at = f"intents.txt:{ln}"
        if what == "step":
            verb = unquote(w[2]).decode().split(" ")[0]
            if verb == "dump":
                need(dumps, f"{at}: the transcript has no dump left")
                mine = m.dump()
                theirs = dumps.pop(0)
                need(mine == theirs, f"{at}: the replayed tree is not the sink's dump:\n{mine}\n--- sink:\n{theirs}")
        elif what in ("dispatch", "fire"):
            block, index, r = int(w[2]), int(w[3]), int(w[-1])
            if what == "dispatch":
                ls = [x for x in m.listeners() if x[0] == block and x[1] == index]
                if r == 1:
                    need(len(ls) == 1, f"{at}: dispatch {block} {index}: {len(ls)} mounted handlers")
                    need(ls[0][2] in VERB_EVENTS.get(verb, {ls[0][2]}), f"{at}: dispatch {block} {index} is a {ls[0][2]} handler, the step is {verb}")
                    blocks.setdefault((block, index), m.nodes[ls[0][3]]["tmpl"])
            elif r == 1:
                need((block, index) in m.subs, f"{at}: fire {block} {index}: no SUB")
        elif what in ("range", "pin"):
            # A host's range or pin of a lazy each (WN8): a turn of its own; the list is mounted.
            need(any(n["lazy"] is not None and n["lazy"][0] == int(w[2]) and n["lazy"][1] == int(w[3]) for n in m.nodes.values()), f"{at}: {what} {w[2]} {w[3]}: no lazy list")
        elif what == "timer":
            need(int(w[2]) in m.timers, f"{at}: timer {w[2]} is not pending")
            del m.timers[int(w[2])]
        elif what == "left":
            if int(w[-1]) == 1:
                need(int(w[2]) in m.leaving, f"{at}: left {w[2]}: not leaving")
                m.leaving.remove(int(w[2]))
    upto(len(turns))
    need(not dumps, f"the transcript has {len(dumps)} dumps more than the steps")
    return states, blocks


def state_lines(states):
    return "".join(json.dumps(s, sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n" for s in states).encode()


def run(case, exe, steps, transcript, header, wire_path, target, update):
    version = header_version(header)
    wire = json.load(open(wire_path, encoding="utf-8"))
    name = os.path.basename(case)
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ, BOINK_CORPUS=tmp, BOINK_CORPUS_VERSION=str(version))
        p = subprocess.run([exe, steps], env=env, stdout=subprocess.PIPE, timeout=60)
        out = p.stdout.decode("utf-8")
        if p.returncode != 0:
            print(out[-2000:])
            sys.exit(f"mobile-parity {name} ({target}): the sink exited {p.returncode}")
        bad = 0
        if out != open(transcript, encoding="utf-8").read():
            print(f"mobile-parity {name} ({target}): the transcript is not {transcript}")
            bad = 1
        files = {f: open(os.path.join(tmp, f), "rb").read() for f in ("turns.bin", "intents.txt")}
    try:
        states, _ = replay(wire, version, files["turns.bin"], files["intents.txt"].decode(), out)
    except Bad as e:
        sys.exit(f"mobile-parity {name} ({target}): the corpus does not replay: {e}")
    files["state.jsonl"] = state_lines(states)
    manifest = {"case": name, "steps": steps, "steps_sha256": sha(open(steps, "rb").read()), "transcript": transcript, "wire_version": version,
                "turns": len(states), "turns_sha256": sha(files["turns.bin"]), "intents_sha256": sha(files["intents.txt"]), "state_sha256": sha(files["state.jsonl"]),
                "clock_start_ms": 1700000000000, "appearance": "light", "targets": ["android", "ios"]}
    files["manifest.json"] = (json.dumps(manifest, indent=2) + "\n").encode()
    if update == "1":
        if target != "android":
            sys.exit("mobile-parity: -Dmobile-parity-update writes the android corpus only")
        os.makedirs(case, exist_ok=True)
        for f, b in files.items():
            open(os.path.join(case, f), "wb").write(b)
        print(f"mobile-parity {name}: wrote {len(states)} turns")
        return bad
    for f, b in files.items():
        path = os.path.join(case, f)
        old = open(path, "rb").read() if os.path.exists(path) else None
        if old != b:
            at = next((i for i in range(min(len(b), len(old or b""))) if b[i] != old[i]), min(len(b), len(old or b"")))
            print(f"mobile-parity {name} ({target}): {f} differs from {path} at byte {at} ({len(b)} bytes, golden {len(old or b'')})")
            bad = 1
    if not bad:
        print(f"mobile-parity {name} ({target}): {len(states)} turns, {len(files['turns.bin'])} bytes, equal to the golden corpus")
    return bad


# ---------------------------------------------------------------- negative mutations

def rebuild(version, turns):
    out = b"BMOB" + struct.pack("<II", version, len(turns))
    for recs, arena in turns:
        out += struct.pack("<II", len(recs), len(arena)) + b"".join(RECORD.pack(*r) for r in recs) + arena
    return out


def mutants(wire_path, pairs):
    wire = json.load(open(wire_path, encoding="utf-8"))
    version = wire["version"]
    failed = 0
    for pair in pairs:
        case, transcript = pair.split("=", 1)
        data = open(os.path.join(case, "turns.bin"), "rb").read()
        intents = open(os.path.join(case, "intents.txt"), encoding="utf-8").read()
        text = open(transcript, encoding="utf-8").read()
        try:
            _, blocks = replay(wire, version, data, intents, text)
        except Bad as e:
            print(f"mobile-parity mutants {os.path.basename(case)}: the golden corpus does not replay: {e}")
            failed = 1
            continue
        turns = read_turns(data, version)

        def edit(fn):
            ts = [([list(r) for r in recs], arena) for recs, arena in turns]
            fn(ts)
            return rebuild(version, [([tuple(r) for r in recs], arena) for recs, arena in ts])

        def first(ts, pred):
            return next((t, k) for t, (recs, _) in enumerate(ts) for k, r in enumerate(recs) if pred(r))

        def code(ts):
            t, k = first(ts, lambda r: r[0] == CLONE)
            ts[t][0][k][0] = MOVE

        def order(ts):
            t, k = first(ts, lambda r: r[0] == HANDLER and r[1] != r[2])
            r = ts[t][0][k]
            r[1], r[2] = r[2], r[1]

        def dropped(ts):
            (block, index), tmpl = next(iter(blocks.items()))
            t, k = first(ts, lambda r: r[0] == TEMPLATE and r[1] == tmpl)
            j = next(j for j in range(k, len(ts[t][0])) if ts[t][0][j][0] == HANDLER and ts[t][0][j][2] == index)
            del ts[t][0][j]
            ts[t][0][k][3] -= 1

        muts = {"op code (CLONE to MOVE)": edit(code), "reordered field (HANDLER a and b)": edit(order), "dropped handler": edit(dropped),
                "wire version": data[:4] + struct.pack("<I", version + 1) + data[8:], "truncated": data[:-1]}
        if any(r[0] == PROTO and r[1] == ELEMENT and arena[r[5]:r[5] + r[6]] == b"screen" for recs, arena in turns for r in recs):
            # A native stack (NV4): a pop gives no LEAVE, so the screen goes with no exit for the container to end.
            def no_leave(ts):
                t, k = first(ts, lambda r: r[0] == LEAVE)
                del ts[t][0][k]

            muts["no LEAVE at a pop"] = edit(no_leave)
        if any(r[0] == LAZY for recs, _ in turns for r in recs):
            # A lazy list (WN8): its LAZY record names an anchor that is not mounted.
            def lazy_anchor(ts):
                t, k = first(ts, lambda r: r[0] == LAZY)
                ts[t][0][k][3] = NONE

            muts["lazy anchor is no node"] = edit(lazy_anchor)
        caught = 0
        for label, bytes_ in muts.items():
            try:
                replay(wire, version, bytes_, intents, text)
                print(f"mobile-parity mutants {os.path.basename(case)}: {label}: not caught")
                failed = 1
            except Bad:
                caught += 1
        print(f"mobile-parity mutants {os.path.basename(case)}: {caught} of {len(muts)} caught ({', '.join(muts)})")
    return failed


if __name__ == "__main__":
    a = sys.argv[1:]
    if a == ["freeze", "--update"]:
        sys.exit(freeze("packages/mobile/boink_mobile.h", "platforms/macos/engine/boink_engine.h", "tests/mobile/wire-v1.json", "tests/mobile/wire.lock", "packages/mobile/boink.zon", True))
    if a[:1] == ["freeze"] and len(a) == 6:
        sys.exit(freeze(*a[1:]))
    if a[:1] == ["run"] and len(a) == 9:
        sys.exit(run(*a[1:]))
    if a[:1] == ["mutants"] and len(a) >= 3:
        sys.exit(mutants(a[1], a[2:]))
    sys.exit(__doc__)
