#!/usr/bin/env python3
# The converter of SP4 (docs/BOINK_CONSOLIDATE.md rows SP4a to SP4c; docs/BOINK_SPECS.md 6.3,
# the map of every old verb to its spec step): it writes an old `.txt` script of the
# desktop harness, the DVUI script driver or tests/e2e/parity.mjs as a `.scm` spec, line for
# line, its comments kept. A verb with a spec step becomes that step; a verb only a host's own
# harness has becomes a `(host ...)` line in an `only` block of that host; a verb the map does
# not name is an error with its line (the converter never drops a line).
#
#   scripts/spec-from-txt.py parity TXT APP OUT [--name NAME] [--hosts HOST...]
#
# parity: a tests/parity script (the shared language of parity.mjs and the desktop harness)
# on its web app, for the web and desktop runners (`(hosts web desktop)`; the DVUI drivers
# have no app of the html vocabulary). `web: STEP` is `(only web STEP)`; `resub` is the web
# host line `(host resub)`. `type SEL "t"` is `fill`: parity.mjs typed into an empty field
# (pressSequentially), which `fill` does too.
# Exit 0 when OUT was written, 1 with `TXT:LINE: why` on standard error.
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


def parity(path, app, out, test_name, hosts):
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
    rel = path
    intro = f"{rel} as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and desktop runners with the same lines."
    para = " ".join([intro] + head)
    lines = [f"; {l}" for l in textwrap.wrap(para, 92, break_on_hyphens=False, break_long_words=False)]
    lines.append(f"(test {q(test_name)}")
    lines.append("  (setup")
    lines.append(f"    (app {q(app)})")
    lines.append(f"    (hosts {' '.join(hosts)}))")
    lines.append("  (steps")
    steps = [("s", s) for s in first] + body
    while steps and steps[-1][0] == "c":
        steps.pop()
    for i, (k, s) in enumerate(steps):
        end = "))" if i == len(steps) - 1 else ""
        lines.append(f"    ; {s}".rstrip() if k == "c" else f"    {s}{end}")
    open(out, "w").write("\n".join(lines) + "\n")


def main(argv):
    if len(argv) < 5 or argv[1] != "parity":
        print("usage: spec-from-txt.py parity TXT APP OUT [--name NAME] [--hosts HOST...]", file=sys.stderr)
        return 2
    _, _, txt, app, out, *rest = argv
    base = txt.rsplit("/", 1)[-1].removesuffix(".txt")
    test_name, hosts = f"Parity {base}", ["web", "desktop"]
    while rest:
        if rest[0] == "--name" and len(rest) > 1:
            test_name, rest = rest[1], rest[2:]
        elif rest[0] == "--hosts":
            hosts, rest = rest[1:], []
        else:
            print(f"spec-from-txt: unknown argument {rest[0]}", file=sys.stderr)
            return 2
    try:
        parity(txt, app, out, test_name, hosts)
    except Bad as e:
        print(f"spec-from-txt: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
