#!/usr/bin/env python3
# The converter of SP4 (docs/BOINK_CONSOLIDATE.md rows SP4a to SP4c; docs/BOINK_SPECS.md 6.3,
# the map of every old verb to its spec step): it writes an old `.txt` script of the
# desktop harness, the DVUI script driver or tests/e2e/parity.mjs as a `.scm` spec, line for
# line, its comments kept. A verb with a spec step becomes that step; a verb only a host's own
# harness has becomes a `(host ...)` line in an `only` block of that host; a verb the map does
# not name is an error with its line (the converter never drops a line).
#
#   scripts/spec-from-txt.py parity TXT APP OUT [--name NAME] [--hosts HOST...]
#   scripts/spec-from-txt.py dvui TXT APP OUT [--name NAME] [--hosts HOST...] [--intro TEXT]
#   scripts/spec-from-txt.py desktop TXT APP OUT [--name NAME] [--first N,...] [--intro TEXT]
#
# parity: a tests/parity script (the shared language of parity.mjs and the desktop harness)
# on its web app, for the web and desktop runners (`(hosts web desktop)`, and `(bare)`: the web
# page without its stylesheets, as the desktop window; the DVUI drivers
# have no app of the html vocabulary). `web: STEP` is `(only web STEP)`; `resub` is the web
# host line `(host resub)`. `type SEL "t"` is `fill`: parity.mjs typed into an empty field
# (pressSequentially), which `fill` does too.
# dvui (SP4b): a tests/dvui script of the DVUI script driver (`script.zig`) on its app of the
# dvui vocabulary, for the DVUI drivers (`(hosts dvui dvui-walk)` by default; `--hosts
# dvui-walk` for a script only the walk ran, `--hosts dvui` for the real host's). `args`,
# `sim [N]` and `file` before the first step are setup items; `dvui STEP` is `(only dvui-walk
# STEP)` (plain STEP in a walk-only spec); `type SEL "t"` is `fill` (both DVUI drivers' `type`
# replaces the entry's text); `key K` is `(press "K")` in the spec's chord names; the
# selectors `text "T"` and `name "N"` are the text and label locators, any other selector a
# CSS one, a pick `@n` its `:nth n`; every verb without a spec step is a host line, its
# files (goldens) made paths from the repo root. A trailing `# comment` becomes a comment line.
# desktop (SP4c): a tests/desktop harness script (`--boink-ui`, uiscript.rs) on its app of the
# html vocabulary, for the desktop runner (`(hosts desktop)`). The tokenizer is the dvui
# mode's (script.rs has the same rules). `args` before the first step is a setup item; every
# SEL is a CSS selector (`@n` its `:nth n`); `key K [N]` is N `(press "K")` steps in the
# spec's chord spelling (`shift+Tab` is `"Shift+Tab"`, `ctrl+a` `"Control+a"`); `hover` is
# `pointer-move`; the harness's own steps of BOINK_SPECS 6.3 (`size`, `scheme`, `motion`,
# `ime`, `wheel`, `drag`, `bench wheel`, `screenshot`, `mark`, `labels`, `advance`, `wait`)
# and checks (`expect text/value/count/attr/noattr/checked/focus/visible/law/calls/blocks/
# subs/rect/title "t"/tasks/delta/css/animating/animations/keyframes/frames/entry/scroll
# viewport`) are those steps; every other verb (`type`, `toggle`, `focus`, `pointer`, ...,
# `expect rects`, `expect pixels`, `expect model`, ...) is a host line in an `(only desktop
# ...)` block, a golden made a path from the repo root. The harness takes the first match of
# a selector, a spec locator wants one: `--first N,...` gives the locators of those script
# lines `:nth 0` (the lines where the harness's selector matched more than one element).
# Exit 0 when OUT was written, 1 with `TXT:LINE: why` on standard error.
import os
import re
import sys
import textwrap


class Bad(Exception):
    pass


def words(line):
    """The words of a script line: bare words, and strings (quotes kept off, no escapes)."""
    out, i = [], 0
    while i < len(line):
        c = line[i]
        if c.isspace():
            i += 1
        elif c == '"':
            j = line.find('"', i + 1)
            if j < 0:
                raise Bad("a string without its closing quote")
            out.append(("s", line[i + 1:j]))
            i = j + 1
        else:
            j = i
            while j < len(line) and not line[j].isspace():
                j += 1
            out.append(("w", line[i:j]))
            i = j
    return out


def q(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def css(sel):
    return f"(css {q(sel)})"


NUM = re.compile(r"^-?\d+(\.\d+)?$")
NAME = re.compile(r"^[A-Za-z][A-Za-z0-9-]*$")


def num(w):
    if w[0] != "w" or not NUM.match(w[1]):
        raise Bad(f"a number, got {w[1]!r}")
    return w[1]


def bare(w):
    if w[0] != "w":
        raise Bad(f"a bare word, got the string {w[1]!r}")
    return w[1]


def text(w):
    if w[0] != "s":
        raise Bad(f"a string, got {w[1]!r}")
    return q(w[1])


def name(w):
    return w[1] if w[0] == "w" and NAME.match(w[1]) else q(w[1])


def need(ws, n, form):
    if len(ws) != n:
        raise Bad(f"{form} takes {n - 1} word(s), got {len(ws) - 1}")


def parity_expect(ws):
    """An `expect ...` line of the parity language as its spec step."""
    if len(ws) < 2:
        raise Bad("expect without a check")
    k = bare(ws[1])
    a = ws[2:]
    if k == "law":
        need(ws, 2, "expect law")
        return "(expect-law)"
    if k == "css":
        need(ws, 5, "expect css SEL PROP V")
        return f"(expect-css {css(bare(a[0]))} {name(a[1])} {text(a[2])})"
    if k in ("text", "entry"):
        need(ws, 4, f"expect {k} SEL V")
        return f"(expect-{k} {css(bare(a[0]))} {text(a[1])})"
    if k == "count":
        need(ws, 4, "expect count SEL N")
        return f"(expect-count {css(bare(a[0]))} {num(a[1])})"
    if k == "attr":
        need(ws, 5, "expect attr SEL NAME V")
        return f"(expect-attr {css(bare(a[0]))} {name(a[1])} {text(a[2])})"
    if k == "noattr":
        need(ws, 4, "expect noattr SEL NAME")
        return f"(expect-no-attr {css(bare(a[0]))} {name(a[1])})"
    if k == "animating":
        need(ws, 3, "expect animating B")
        if bare(a[0]) not in ("true", "false"):
            raise Bad("expect animating takes true or false")
        return f"(expect-animating {a[0][1]})"
    if k == "animations":
        if len(a) == 3 and a[2] == ("w", "subtree"):
            return f"(expect-animations {css(bare(a[0]))} {num(a[1])} subtree)"
        need(ws, 4, "expect animations SEL N [subtree]")
        return f"(expect-animations {css(bare(a[0]))} {num(a[1])})"
    if k == "rect":
        need(ws, 7, "expect rect SEL X Y W H")
        return f"(expect-rect {css(bare(a[0]))} {' '.join(num(x) for x in a[1:])})"
    if k == "scroll":
        if len(a) == 3 and a[0] == ("w", "viewport"):
            return f"(expect-scroll {num(a[1])} {num(a[2])})"
        raise Bad("expect scroll of an element has no parity meaning on the web")
    if k in ("subs", "calls", "keyframes", "frames", "blocks"):
        need(ws, 3, f"expect {k} N")
        return f"(expect-{k} {num(a[0])})"
    raise Bad(f"expect {k} is not in the parity map (docs/BOINK_SPECS.md 6.3)")


def parity_step(line):
    """One parity line as its spec step."""
    ws = words(line)
    v = bare(ws[0])
    a = ws[1:]
    if v == "expect":
        return parity_expect(ws)
    if v == "until":
        if len(a) < 2 or a[1] != ("w", "expect"):
            raise Bad("until MS expect ...")
        return f"(until {num(a[0])} {parity_expect(a[1:])})"
    if v == "size":
        if len(a) not in (2, 3):
            raise Bad("size W H [SCALE]")
        return f"(size {' '.join(num(x) for x in a)})"
    if v in ("advance", "wait"):
        need(ws, 2, f"{v} MS")
        return f"({v} {num(a[0])})"
    if v == "click":
        need(ws, 2, "click SEL")
        return f"(click {css(bare(a[0]))})"
    if v == "type":
        need(ws, 3, 'type SEL "t"')
        return f"(fill {css(bare(a[0]))} {text(a[1])})"
    if v == "key":
        need(ws, 2, "key K")
        return f"(press {q(bare(a[0]))})"
    if v in ("motion", "scheme"):
        need(ws, 2, f"{v} X")
        return f"({v} {bare(a[0])})"
    if v == "wheel":
        need(ws, 3, "wheel SEL DY")
        return f"(wheel {css(bare(a[0]))} {num(a[1])})"
    if v == "resub":
        need(ws, 1, "resub")
        return "(host resub)"
    raise Bad(f"{v} is not in the parity map (docs/BOINK_SPECS.md 6.3)")


def parity(path, app, out, test_name, hosts, intro):
    src = open(path).read().split("\n")
    head, body, seen_step, first = [], [], False, []
    for n, raw in enumerate(src, 1):
        line = raw.strip()
        try:
            if line == "":
                continue
            if line.startswith("#"):
                c = line[1:].strip()
                if seen_step:
                    body.append(("c", c))
                else:
                    head.append(c)
                continue
            web = line.startswith("web:")
            step = line[4:].strip() if web else line
            s = parity_step(step)
            if web:
                s = f"(only web {s})"
            # A size line before the first other step (the header's comments may follow it)
            # stays the first step.
            if not seen_step and step.startswith("size "):
                first.append(s)
                continue
            seen_step = True
            body.append(("s", s))
        except Bad as e:
            raise Bad(f"{path}:{n}: {e}") from None
    para = " ".join([intro] + head)
    lines = [f"; {l}" for l in textwrap.wrap(para, 92, break_on_hyphens=False, break_long_words=False)]
    lines.append(f"(test {q(test_name)}")
    lines.append("  (setup")
    lines.append(f"    (app {q(app)})")
    # The web page without its stylesheets, as the desktop window (BOINK_SPECS 6.11).
    lines.append("    (bare)")
    lines.append(f"    (hosts {' '.join(hosts)}))")
    lines.append("  (steps")
    steps = [("s", s) for s in first] + body
    while steps and steps[-1][0] == "c":
        steps.pop()
    for i, (k, s) in enumerate(steps):
        end = "))" if i == len(steps) - 1 else ""
        lines.append(f"    ; {s}".rstrip() if k == "c" else f"    {s}{end}")
    open(out, "w").write("\n".join(lines) + "\n")


# ---------------------------------------------------------------- dvui (SP4b)

def dvui_words(line):
    """The words of a DVUI script line as script.zig's tokenizer reads it: bare words,
    strings (escapes decoded: \n, \t, else the character), a bare `@K` the line's pick,
    and `#` with a space or the line's end starting a comment. (words, pick, comment)."""
    out, pick, i = [], None, 0
    while i < len(line):
        c = line[i]
        if c in " \t":
            i += 1
            continue
        if c == "#" and (i + 1 == len(line) or line[i + 1] in " \t"):
            return out, pick, line[i + 1:].strip()
        if c == '"':
            buf, i = [], i + 1
            while True:
                if i >= len(line):
                    raise Bad("a string without its closing quote")
                d = line[i]
                if d == '"':
                    break
                if d == "\\":
                    i += 1
                    if i >= len(line):
                        raise Bad("a string ends in an escape")
                    buf.append({"n": "\n", "t": "\t"}.get(line[i], line[i]))
                else:
                    buf.append(d)
                i += 1
            out.append(("s", "".join(buf)))
            i += 1
            continue
        j = i
        while j < len(line) and line[j] not in " \t":
            j += 1
        w = line[i:j]
        i = j
        if w[0] == "@" and len(w) > 1:
            if not w[1:].isdigit():
                raise Bad(f"{w} is not a pick")
            if pick is not None:
                raise Bad("a second pick")
            pick = int(w[1:])
            continue
        out.append(("w", w))
    return out, pick, None


def sq(s):
    """A .scm string: the escapes the spec reader takes (\n, \r, \t, \", \\)."""
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t") + '"'


SYM = re.compile(r"^[A-Za-z_][A-Za-z0-9_-]*$")
INT = re.compile(r"^(0|-?[1-9][0-9]*)$")


def host_word(w):
    """One word of a host line: a bare word when the spec reader keeps it a word, else a string."""
    t = w[1]
    if w[0] == "w" and ((SYM.match(t) and t not in ("true", "false")) or INT.match(t)):
        return t
    return sq(t)


# The script driver's key names (script.zig `key`, DVUI's enum) as the spec's chord names.
KEYS = {"enter": "Enter", "tab": "Tab", "escape": "Escape", "backspace": "Backspace", "delete": "Delete",
        "home": "Home", "end": "End", "page_up": "PageUp", "page_down": "PageDown", "up": "ArrowUp",
        "down": "ArrowDown", "left": "ArrowLeft", "right": "ArrowRight", "space": "Space", "insert": "Insert"}
MODS = {"ctrl": "Control", "shift": "Shift", "alt": "Alt"}


def chord(k):
    *mods, key = k.split("+")
    out = []
    for m in mods:
        if m not in MODS:
            raise Bad(f"key: unknown modifier {m}")
        out.append(MODS[m])
    if key in KEYS:
        out.append(KEYS[key])
    elif re.fullmatch(r"f([1-9]|1[0-9]|2[0-5])", key):
        out.append(key.upper())
    elif re.fullmatch(r"[a-z0-9]", key):
        out.append(key)
    else:
        raise Bad(f"key: no chord name for {key}")
    return "+".join(out)


def dvui_loc(ws, pick):
    """The locator of an action's or a check's selector words: `text "T"` and `name "N"`
    (the script's text and accessible-name selectors), else a CSS selector. (loc, rest)."""
    nth = f" :nth {pick}" if pick is not None else ""
    if len(ws) >= 2 and ws[0] == ("w", "text") and ws[1][0] == "s":
        return f"(text {sq(ws[1][1])}{nth})", ws[2:]
    if len(ws) >= 2 and ws[0] == ("w", "name") and ws[1][0] == "s":
        return f"(label {sq(ws[1][1])}{nth})", ws[2:]
    if not ws:
        raise Bad("a selector is missing")
    return f"(css {sq(ws[0][1])}{nth})", ws[1:]


# The directory of the script being converted: a host line's file (a golden such as
# `"../goldens/x.rects"`, from the script's directory) becomes a path from the repo root,
# where the spec drivers run.
SCRIPT_DIR = "."


def from_root(w):
    """A word naming a file beside the script (a string, or the desktop harness's bare word
    such as `goldens/layout.rects`) as a string path from the repo root."""
    if "/" in w[1]:
        p = os.path.normpath(os.path.join(SCRIPT_DIR, w[1]))
        if os.path.isfile(p):
            return ("s", os.path.relpath(p))
    return w


def host_line(ws, pick):
    p = f" @{pick}" if pick is not None else ""
    if ws[0][0] != "w":
        raise Bad("a host line starts with its verb")
    return "(host " + " ".join([ws[0][1]] + [host_word(from_root(w)) for w in ws[1:]]) + p + ")"


def dvui_expect(ws, pick):
    """An `expect ...` line (ws without `expect`) as its spec step, or a host line."""
    k = ws[0][1] if ws and ws[0][0] == "w" else None
    a = ws[1:]
    if k == "law" and not a:
        return "(expect-law)"
    if k in ("calls", "blocks") and len(a) == 1 and pick is None:
        return f"(expect-{k} {num(a[0])})"
    if k == "text" and len(a) == 2 and a[1][0] == "s":
        loc, _ = dvui_loc(a[:1], pick)
        return f"(expect-text {loc} {sq(a[1][1])})"
    if k == "count" and len(a) == 2:
        loc, _ = dvui_loc(a[:1], pick)
        return f"(expect-count {loc} {num(a[1])})"
    if k == "attr" and len(a) == 3:
        loc, _ = dvui_loc(a[:1], pick)
        if a[2][1] == "<none>":
            return f"(expect-no-attr {loc} {sq(a[1][1])})"
        return f"(expect-attr {loc} {sq(a[1][1])} {sq(a[2][1])})"
    if k == "checked" and len(a) == 2 and a[1][1] in ("true", "false"):
        loc, _ = dvui_loc(a[:1], pick)
        return f"(expect-checked {loc} {a[1][1]})"
    if k == "focused" and len(a) == 1:
        loc, _ = dvui_loc(a, pick)
        return f"(expect-focused {loc})"
    if k == "tasks":
        if any(w[0] != "s" for w in a):
            raise Bad("expect tasks takes strings")
        return "(expect-tasks" + "".join(" " + sq(w[1]) for w in a) + ")"
    if k in ("value", "visible", "subs", "rect", "css", "animating", "animations", "keyframes", "frames", "entry", "noattr", "focus"):
        raise Bad(f"expect {k} is not in the dvui map (docs/BOINK_SPECS.md 6.3)")
    return host_line([("w", "expect")] + ws, pick)


def dvui_step(ws, pick):
    """One DVUI script line as its spec step (BOINK_SPECS 6.3), or a host line."""
    v = ws[0][1]
    a = ws[1:]
    if ws[0][0] != "w":
        raise Bad("a line starts with its verb")
    if v == "expect":
        if not a:
            raise Bad("expect without a check")
        return dvui_expect(a, pick)
    if v == "until":
        if len(a) < 3 or a[1] != ("w", "expect"):
            raise Bad("until MS expect ...")
        return f"(until {num(a[0])} {dvui_expect(a[2:], pick)})"
    if v == "click" and a:
        loc, rest = dvui_loc(a, pick)
        if not rest:
            return f"(click {loc})"
    if v == "type" and len(a) >= 2:
        loc, rest = dvui_loc(a, pick)
        if len(rest) == 1 and rest[0][0] == "s":
            return f"(fill {loc} {sq(rest[0][1])})"
    if v == "hover" and len(a) == 1:
        loc, _ = dvui_loc(a, pick)
        return f"(pointer-move {loc})"
    if v == "key":
        need(ws, 2, "key K")
        if pick is not None:
            raise Bad("key takes no pick")
        return f"(press {sq(chord(a[0][1]))})"
    if v in ("advance", "wait") and len(a) == 1 and pick is None:
        return f"({v} {num(a[0])})"
    if v == "scheme" and len(a) == 1:
        return f"(scheme {bare(a[0])})"
    if v in ("args", "sim", "dvui"):
        raise Bad(f"{v} where the map has no step for it (args and sim go first)")
    return host_line(ws, pick)


def dvui(path, app, out, test_name, hosts, intro):
    global SCRIPT_DIR
    SCRIPT_DIR = os.path.dirname(path) or "."
    src = open(path).read().split("\n")
    head, body, seen_step, setup = [], [], False, []
    walk_only = hosts == ["dvui-walk"]
    for n, raw in enumerate(src, 1):
        line = raw.strip()
        try:
            if line == "":
                continue
            if line.startswith("#") and (len(line) == 1 or line[1] in " \t"):
                c = line[1:].strip()
                (body.append(("c", c)) if seen_step else head.append(c))
                continue
            ws, pick, comment = dvui_words(line)
            if not ws:
                raise Bad("a line with no words")
            v = ws[0]
            # The setup lines of the script's start (BOINK_SPECS 6.3): args, sim, file.
            if not seen_step and v == ("w", "args") and len(ws) == 2 and ws[1][0] == "s":
                setup.append(f"(args {sq(ws[1][1])})")
                continue
            if not seen_step and v == ("w", "sim") and len(ws) <= 2:
                setup.append(f"(seed {num(ws[1]) if len(ws) == 2 else 0})")
                continue
            if not seen_step and v == ("w", "file") and len(ws) == 3 and ws[2][0] == "s":
                setup.append(f"(file {sq(ws[1][1])} \"text/plain\" {sq(ws[2][1])})")
                continue
            walk = v == ("w", "dvui")
            if walk:
                ws = ws[1:]
                if not ws:
                    raise Bad("dvui without a step")
            s = dvui_step(ws, pick)
            # A host line runs in an `only` block of the hosts (the parser's rule); a `dvui`
            # line on the walk only.
            only = None
            if walk and not walk_only:
                only = "dvui-walk"
            elif "(host " in s:
                only = " ".join(hosts)
            seen_step = True
            if comment:
                body.append(("c", comment))
            body.append(("s", s, only))
        except Bad as e:
            raise Bad(f"{path}:{n}: {e}") from None
    write_spec(out, intro, head, test_name, f"    (app {q(app)} dvui)", setup, hosts, body)


# ---------------------------------------------------------------- desktop (SP4c)

DESKTOP_MODS = {"ctrl": "Control", "control": "Control", "alt": "Alt", "shift": "Shift", "meta": "Meta", "super": "Meta"}
DESKTOP_MOD_ORDER = ["Control", "Alt", "Shift", "Meta"]
# The host steps (`Step.host_steps`): the parser wants them in an `only` block.
DESKTOP_HOST_STEP = re.compile(r"^\((until \d+ \()?(ime|drag|screenshot|mark|delta|bench|labels)[ )]")


def desktop_chord(k):
    """A harness key (`uiscript::parse_key`: `shift+Tab`, `ctrl+a`, `Enter`) in the spec's
    chord spelling (modifiers Control, Alt, Shift, Meta in that order)."""
    *mods, key = k.split("+")
    if key == "" and k.endswith("+"):
        mods, key = k[:-1].split("+")[:-1], "+"
    got = []
    for m in mods:
        if m.lower() not in DESKTOP_MODS:
            raise Bad(f"key: unknown modifier {m}")
        got.append(DESKTOP_MODS[m.lower()])
    if not key:
        raise Bad(f"key: no key in {k}")
    return "+".join([m for m in DESKTOP_MOD_ORDER if m in got] + [key])


def desktop_loc(w, pick, first):
    """The locator of a harness selector word: always CSS (Blitz's query_selector_all)."""
    if w[0] != "w" and w[0] != "s":
        raise Bad("a selector is missing")
    if pick is not None:
        return f"(css {sq(w[1])} :nth {pick})"
    return f"(css {sq(w[1])} :nth 0)" if first else f"(css {sq(w[1])})"


def desktop_expect(ws, pick, first):
    """An `expect ...` line (ws without `expect`) as its spec step, or a host line."""
    k = ws[0][1] if ws and ws[0][0] == "w" else None
    a = ws[1:]
    loc = lambda: desktop_loc(a[0], pick, first)
    if k == "law" and not a:
        return "(expect-law)"
    if k in ("calls", "blocks", "subs", "keyframes", "frames") and len(a) == 1 and pick is None:
        return f"(expect-{k} {num(a[0])})"
    if k in ("text", "value", "entry") and len(a) == 2 and a[1][0] == "s":
        return f"(expect-{k} {loc()} {sq(a[1][1])})"
    if k == "count" and len(a) == 2:
        return f"(expect-count {loc()} {num(a[1])})"
    if k == "attr" and len(a) == 3 and a[2][0] == "s":
        return f"(expect-attr {loc()} {sq(a[1][1])} {sq(a[2][1])})"
    if k == "noattr" and len(a) == 2:
        return f"(expect-no-attr {loc()} {sq(a[1][1])})"
    if k == "checked" and len(a) == 2 and a[1] in (("w", "true"), ("w", "false")):
        return f"(expect-checked {loc()} {a[1][1]})"
    if k == "focus" and len(a) == 1:
        return f"(expect-focused {loc()})"
    if k == "visible" and len(a) == 1:
        return f"(expect-visible {loc()})"
    if k == "rect" and len(a) == 5:
        return f"(expect-rect {loc()} {' '.join(num(x) for x in a[1:])})"
    if k == "title" and len(a) == 1 and a[0][0] == "s" and pick is None:
        return f"(expect-document-title {sq(a[0][1])})"
    if k == "tasks" and pick is None:
        if any(w[0] != "s" for w in a):
            raise Bad("expect tasks takes strings")
        return "(expect-tasks" + "".join(" " + sq(w[1]) for w in a) + ")"
    if k == "delta" and len(a) == 4 and pick is None:
        return f"(delta {sq(a[0][1])} {bare(a[1])} {num(a[2])} {num(a[3])})"
    if k == "css" and len(a) == 3 and a[2][0] == "s":
        return f"(expect-css {loc()} {bare(a[1])} {sq(a[2][1])})"
    if k == "animating" and len(a) == 1 and a[0] in (("w", "true"), ("w", "false")):
        return f"(expect-animating {a[0][1]})"
    if k == "animations" and len(a) in (2, 3):
        if len(a) == 3 and a[2] != ("w", "subtree"):
            raise Bad("expect animations SEL N [subtree]")
        return f"(expect-animations {loc()} {num(a[1])}{' subtree' if len(a) == 3 else ''})"
    if k == "scroll" and len(a) == 3 and a[0] == ("w", "viewport"):
        return f"(expect-scroll {num(a[1])} {num(a[2])})"
    return host_line([("w", "expect")] + ws, pick)


def desktop_step(ws, pick, first):
    """One harness line as its spec steps (a list: `key K N` is N steps), or a host line."""
    if ws[0][0] != "w":
        raise Bad("a line starts with its verb")
    v = ws[0][1]
    a = ws[1:]
    if v == "expect":
        if not a:
            raise Bad("expect without a check")
        return [desktop_expect(a, pick, first)]
    if v == "until":
        if len(a) < 3 or a[1] != ("w", "expect"):
            raise Bad("until MS expect ...")
        return [f"(until {num(a[0])} {desktop_expect(a[2:], pick, first)})"]
    if v == "click" and len(a) == 1:
        return [f"(click {desktop_loc(a[0], pick, first)})"]
    if v == "hover" and len(a) == 1:
        return [f"(pointer-move {desktop_loc(a[0], pick, first)})"]
    if v == "key" and len(a) in (1, 2) and pick is None:
        n = int(num(a[1])) if len(a) == 2 else 1
        return [f"(press {sq(desktop_chord(a[0][1]))})"] * n
    if v in ("advance", "wait") and len(a) == 1 and pick is None:
        return [f"({v} {num(a[0])})"]
    if v == "size" and len(a) in (2, 3) and pick is None:
        return [f"(size {' '.join(num(x) for x in a)})"]
    if v in ("scheme", "motion") and len(a) == 1 and pick is None:
        return [f"({v} {bare(a[0])})"]
    if v == "ime" and a and pick is None:
        what = bare(a[0])
        if what in ("enable", "disable") and len(a) == 1:
            return [f"(ime {what})"]
        if what == "commit" and len(a) == 2:
            return [f"(ime commit {text(a[1])})"]
        if what == "preedit" and len(a) in (2, 3):
            return [f"(ime preedit {sq(a[1][1])}{' ' + num(a[2]) if len(a) == 3 else ''})"]
        raise Bad("ime enable|disable|preedit \"t\" [CURSOR]|commit \"t\"")
    if v == "wheel" and len(a) == 2:
        return [f"(wheel {desktop_loc(a[0], pick, first)} {num(a[1])})"]
    if v == "drag" and len(a) == 5:
        return [f"(drag {desktop_loc(a[0], pick, first)} {' '.join(num(x) for x in a[1:])})"]
    if v == "bench" and len(a) == 4 and a[0] == ("w", "wheel"):
        return [f"(bench wheel {desktop_loc(a[1], pick, first)} {num(a[2])} {num(a[3])})"]
    if v == "screenshot" and len(a) == 1 and pick is None:
        return [f"(screenshot {sq(a[0][1])})"]
    if v == "mark" and len(a) == 1 and pick is None:
        return [f"(mark {sq(a[0][1])})"]
    if v == "labels" and not a and pick is None:
        return ["(labels)"]
    if v in ("args", "sim", "real", "web:", "dvui"):
        raise Bad(f"{v} where the desktop map has no step for it (args goes first)")
    return [host_line(ws, pick)]


def desktop(path, app, out, test_name, intro, first_lines):
    global SCRIPT_DIR
    SCRIPT_DIR = os.path.dirname(path) or "."
    src = open(path).read().split("\n")
    head, body, seen_step, setup = [], [], False, []
    for n, raw in enumerate(src, 1):
        line = raw.strip()
        try:
            if line == "":
                continue
            if line.startswith("#") and (len(line) == 1 or line[1] in " \t"):
                c = line[1:].strip()
                (body.append(("c", c)) if seen_step else head.append(c))
                continue
            ws, pick, comment = dvui_words(line)
            if not ws:
                raise Bad("a line with no words")
            if not seen_step and not setup and ws[0] == ("w", "args") and len(ws) == 2 and ws[1][0] == "s":
                setup.append(f"(args {sq(ws[1][1])})")
                continue
            steps = desktop_step(ws, pick, n in first_lines)
            seen_step = True
            if comment:
                body.append(("c", comment))
            for s in steps:
                body.append(("s", s, "desktop" if "(host " in s or DESKTOP_HOST_STEP.match(s) else None))
        except Bad as e:
            raise Bad(f"{path}:{n}: {e}") from None
    write_spec(out, intro, head, test_name, f"    (app {q(app)})", setup, ["desktop"], body)


def write_spec(out, intro, head, test_name, app_line, setup, hosts, steps):
    """The spec file: the header comments, the setup, the steps with each run of one
    `only` block's steps in one block (the comments between them inside)."""
    para = " ".join([intro] + head)
    lines = [f"; {l}" for l in textwrap.wrap(para, 92, break_on_hyphens=False, break_long_words=False)]
    lines.append(f"(test {q(test_name)}")
    lines.append("  (setup")
    lines.append(app_line)
    for s in setup:
        lines.append(f"    {s}")
    lines.append(f"    (hosts {' '.join(hosts)}))")
    lines.append("  (steps")
    steps = list(steps)
    while steps and steps[-1][0] == "c":
        steps.pop()
    groups = []
    for i, item in enumerate(steps):
        if item[0] == "c":
            nxt = next((x for x in steps[i + 1:] if x[0] == "s"), None)
            inside = groups and groups[-1][0] is not None and nxt is not None and nxt[2] == groups[-1][0]
            if inside:
                groups[-1][1].append(item)
            else:
                groups.append((None, [item]))
            continue
        only = item[2]
        if only is not None and groups and groups[-1][0] == only:
            groups[-1][1].append(item)
        else:
            groups.append((only, [item]))
    out_lines = []
    for only, items in groups:
        if only is None:
            out_lines += [f"    ; {x[1]}".rstrip() if x[0] == "c" else f"    {x[1]}" for x in items]
        elif len(items) == 1:
            out_lines.append(f"    (only {only} {items[0][1]})")
        else:
            out_lines.append(f"    (only {only}")
            out_lines += [f"      ; {x[1]}".rstrip() if x[0] == "c" else f"      {x[1]}" for x in items]
            out_lines[-1] += ")"
    out_lines[-1] += "))"
    lines += out_lines
    open(out, "w").write("\n".join(lines) + "\n")


# ---------------------------------------------------------------- sched (SP4e)

def sched_loc(w, pick, check):
    """The locator of a task script's selector (the text-DOM driver's `--script` and the DVUI
    script driver's, both CSS): an html selector, which the DVUI CSS engine matches through
    its type aliases (`div` a `row`, `input` a `text_input`, `main` a `column`). A check of
    the old drivers read a selector's first match: a check's locator without a pick takes
    `:nth 0`, unless the selector is one id."""
    if w[0] not in ("w", "s"):
        raise Bad("a selector is missing")
    sel = w[1]
    if pick is not None:
        return f"(css {sq(sel)} :nth {pick})"
    if check and not re.fullmatch(r"#[A-Za-z][\w-]*", sel):
        return f"(css {sq(sel)} :nth 0)"
    return f"(css {sq(sel)})"


def sched_expect(ws, pick):
    """An `expect ...` line of a task script (ws without `expect`) as its spec steps."""
    k = ws[0][1] if ws and ws[0][0] == "w" else None
    a = ws[1:]
    if k == "law" and not a:
        return ["(expect-law)"]
    if k in ("calls", "blocks") and len(a) == 1 and pick is None:
        return [f"(expect-{k} {num(a[0])})"]
    if k == "text" and len(a) == 2 and a[1][0] == "s":
        return [f"(expect-text {sched_loc(a[0], pick, True)} {sq(a[1][1])})"]
    if k == "attr" and len(a) == 3:
        loc = sched_loc(a[0], pick, True)
        if a[2][1] == "<none>":
            return [f"(expect-no-attr {loc} {sq(a[1][1])})"]
        return [f"(expect-attr {loc} {sq(a[1][1])} {sq(a[2][1])})"]
    if k == "texts" and a and pick is None:
        # `expect texts SEL "a" "b"`: the count of the matches, then each one's text.
        if any(w[0] != "s" for w in a[1:]):
            raise Bad("expect texts takes strings")
        sel = sq(a[0][1])
        return [f"(expect-count (css {sel}) {len(a) - 1})"] + [f"(expect-text (css {sel} :nth {i}) {sq(w[1])})" for i, w in enumerate(a[1:])]
    if k == "tasks" and pick is None:
        if any(w[0] != "s" for w in a):
            raise Bad("expect tasks takes strings")
        return ["(expect-tasks" + "".join(" " + sq(w[1]) for w in a) + ")"]
    if k in ("running", "sent", "conns", "abandoned", "clipboard", "file", "started", "task_log", "model"):
        return [host_line([("w", "expect")] + ws, pick)]
    raise Bad(f"expect {k} is not in the sched map")


def sched_step(ws, pick):
    """One task script line as its spec steps (the actions of the text-DOM driver: an event at
    the element's handler, no input simulated)."""
    v = ws[0][1]
    a = ws[1:]
    if ws[0][0] != "w":
        raise Bad("a line starts with its verb")
    if v == "expect":
        if not a:
            raise Bad("expect without a check")
        return sched_expect(a, pick)
    if v == "until":
        if len(a) < 3 or a[1] != ("w", "expect"):
            raise Bad("until MS expect ...")
        inner = sched_expect(a[2:], pick)
        if len(inner) != 1:
            raise Bad("until of more than one check")
        return [f"(until {num(a[0])} {inner[0]})"]
    if v == "click" and len(a) == 1:
        return [f"(click {sched_loc(a[0], pick, False)})"]
    if v == "type" and len(a) == 2 and a[1][0] == "s":
        return [f"(dispatch {sched_loc(a[0], pick, False)} input {sq(a[1][1])})"]
    if v == "fire" and len(a) == 3 and a[2][0] == "s":
        return [f"(dispatch {sched_loc(a[0], pick, False)} {bare(a[1])} {sq(a[2][1])})"]
    if v == "toggle" and len(a) == 1:
        return [f"(check {sched_loc(a[0], pick, False)})"]
    if v in ("advance", "wait") and len(a) == 1 and pick is None:
        return [f"({v} {num(a[0])})"]
    if v in ("route", "ws", "process", "chooser", "file", "max_tasks", "real", "sim", "clipboard"):
        return [host_line(ws, pick)]
    raise Bad(f"{v} is not in the sched map")


# The steps the parser wants in an `only` block (`Step.host_steps`).
SCHED_HOST_STEP = re.compile(r"^\((until \d+ \()?(host|dispatch)[ )]")


def sched(path, app, dvui_app, out, test_name, intro):
    """A task script of tests/desktop/sched (the text-DOM driver's, html selectors; the
    DVUI suite's twin has the same lines with DVUI selectors) as one spec for the desktop and
    DVUI drivers. `args` first and a `sim [N]` before any other step are setup items; a `sim`
    after the host lines of its world (routes, peers, files, processes) stays there, a host
    line, since the simulation then starts the mount's tasks. With no DVUI_APP (a script the
    desktop alone ran: search-real) the spec is the desktop's."""
    only = "desktop dvui" if dvui_app else "desktop"
    src = open(path).read().split("\n")
    head, body, seen_step, setup = [], [], False, []
    for n, raw in enumerate(src, 1):
        line = raw.strip()
        try:
            if line == "":
                continue
            if line.startswith("#") and (len(line) == 1 or line[1] in " \t"):
                c = line[1:].strip()
                (body.append(("c", c)) if seen_step else head.append(c))
                continue
            ws, pick, comment = dvui_words(line)
            if not ws:
                raise Bad("a line with no words")
            v = ws[0]
            if not seen_step and v == ("w", "args") and len(ws) == 2 and ws[1][0] == "s":
                setup.append(f"(args {sq(ws[1][1])})")
                continue
            if not seen_step and v == ("w", "sim") and len(ws) <= 2:
                setup.append(f"(seed {num(ws[1]) if len(ws) == 2 else 0})")
                continue
            seen_step = True
            if comment:
                body.append(("c", comment))
            for st in sched_step(ws, pick):
                body.append(("s", st, only if SCHED_HOST_STEP.match(st) else None))
        except Bad as e:
            raise Bad(f"{path}:{n}: {e}") from None
    apps = f"    (app {q(app)})" + (f"\n    (app {q(dvui_app)} dvui)" if dvui_app else "")
    write_spec(out, intro, head, test_name, apps, setup, only.split(), body)


def main(argv):
    usage = "usage: spec-from-txt.py parity|dvui|desktop|sched TXT APP OUT [--name NAME] [--hosts HOST...] [--first N,...] [--dvui-app APP] [--intro TEXT]"
    if len(argv) < 5 or argv[1] not in ("parity", "dvui", "desktop", "sched"):
        print(usage, file=sys.stderr)
        return 2
    _, mode, txt, app, out, *rest = argv
    base = txt.rsplit("/", 1)[-1].removesuffix(".txt")
    first = set()
    dvui_app = None
    if mode == "sched":
        test_name, hosts = f"Sched {base}", ["desktop", "dvui"]
    elif mode == "parity":
        test_name, hosts = f"Parity {base}", ["web", "desktop"]
    elif mode == "desktop":
        suite = txt.rsplit("/", 2)[-2]
        test_name, hosts = f"Desktop {suite}/{base}", ["desktop"]
    else:
        suite = txt.rsplit("/", 2)[-2]
        test_name, hosts = f"DVUI {suite}/{base}", ["dvui", "dvui-walk"]
    if mode == "sched":
        twin = f"tests/dvui/sched/{base}.txt"
        intro = f"Converted from {txt}{f' (and its DVUI twin {twin})' if os.path.isfile(twin) else ''} by scripts/spec-from-txt.py sched (docs/BOINK_SPECS.md 6.10, SP4e)."
    elif mode == "parity":
        intro = f"{txt} as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and desktop runners with the same lines."
    elif mode == "desktop":
        intro = f"Converted from {txt} by scripts/spec-from-txt.py desktop (docs/BOINK_SPECS.md 6.9, SP4c)."
    else:
        intro = f"Converted from {txt} by scripts/spec-from-txt.py dvui (docs/BOINK_SPECS.md 6.8, SP4b)."
    while rest:
        if rest[0] == "--name" and len(rest) > 1:
            test_name, rest = rest[1], rest[2:]
        elif rest[0] == "--intro" and len(rest) > 1:
            intro, rest = rest[1], rest[2:]
        elif rest[0] == "--first" and len(rest) > 1 and mode == "desktop":
            first, rest = {int(x) for x in rest[1].split(",") if x}, rest[2:]
        elif rest[0] == "--dvui-app" and len(rest) > 1 and mode == "sched":
            dvui_app, rest = rest[1], rest[2:]
        elif rest[0] == "--hosts" and mode not in ("desktop", "sched"):
            hosts, rest = rest[1:], []
        else:
            print(f"spec-from-txt: unknown argument {rest[0]}", file=sys.stderr)
            return 2
    try:
        if mode == "sched":
            sched(txt, app, dvui_app, out, test_name, intro)
        elif mode == "parity":
            parity(txt, app, out, test_name, hosts, intro)
        elif mode == "desktop":
            desktop(txt, app, out, test_name, intro, first)
        else:
            dvui(txt, app, out, test_name, hosts, intro)
    except Bad as e:
        print(f"spec-from-txt: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
