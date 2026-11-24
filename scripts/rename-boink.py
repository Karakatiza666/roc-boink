#!/usr/bin/env python3
"""The rename to Boink (docs/BOINK_RENAME.md). The name map comes from the tables of that doc.

  scripts/rename-boink.py paths   [--apply]   git mv of every tracked path the map changes
  scripts/rename-boink.py content [--apply]   the map on the content of every tracked text file
  scripts/rename-boink.py map FILE            print FILE with the map applied (the R3 map check)
  scripts/rename-boink.py name TEXT           print TEXT with the map applied

Without --apply it is a dry run: it prints the changes, the collision guard and every row-9
match (bare `shp` left over after rows 1 to 8). The run stops (exit 1) when the guard is not
empty. Patches (platforms/desktop/patches/**), CHANGELOG.md (D9), the plan and this script
are not changed. `roc-shpadoinkle` and `roc_shpadoinkle` (the repository name) stay until R6.
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLAN = os.path.join(ROOT, "docs", "BOINK_RENAME.md")
SKIP_PREFIX = ("platforms/desktop/patches/",)
SKIP_FILES = {"CHANGELOG.md", "docs/BOINK_RENAME.md", "scripts/rename-boink.py"}


def die(msg):
    sys.exit("rename-boink: " + msg)


def cells(line):
    return [c.strip() for c in line.strip().strip("|").split("|")]


def ticks(cell):
    return re.findall(r"`([^`]+)`", cell)


def read_plan():
    """Rows of the decision table (by #) and of the name map (by order)."""
    dec, rows = {}, {}
    for line in open(PLAN, encoding="utf-8"):
        if not line.startswith("|"):
            continue
        c = cells(line)
        if re.fullmatch(r"D\d+", c[0]):
            dec[c[0]] = c
        elif re.fullmatch(r"\d+", c[0]) and len(c) == 3:
            rows[int(c[0])] = c
    return dec, rows


def pairs_to(cell):
    return re.findall(r"`([^`]+)` to `([^`]+)`", cell)


def build_map():
    """A list of (row, compiled regex, replacement) in the order of section 3."""
    dec, rows = read_plan()
    subs = []

    def lit(row, old, new, left="", right=""):
        subs.append((row, re.compile(left + re.escape(old) + right), new))

    # Row 1: doc names of D6 (without .md too, so `SHPC_DESIGN` never becomes `BOINK_DESIGN`)
    # and the build steps of D7. The longest first: `e2e-shp-port` before `e2e-shp`.
    d6 = [(o[:-3], n[:-3]) for o, n in pairs_to(dec["D6"][2]) if "_X." not in o]
    d7 = sorted(pairs_to(dec["D7"][2]), key=lambda p: -len(p[0]))
    if len(d6) != 3 or len(d7) != 6:
        die("D6 or D7 in the plan does not have the expected pairs: %r %r" % (d6, d7))
    for o, n in d6:
        lit(1, o, n, r"(?<![A-Za-z0-9])", r"(?![A-Za-z0-9])")
    for o, n in d7:
        lit(1, o, n, r"(?<![A-Za-z0-9_-])", r"(?![A-Za-z0-9_])")
        # The same build step in a Zig or JS name: `e2e_shp_port`, `e2e_shp`.
        if o.startswith("e2e-"):
            lit(1, o.replace("-", "_"), n.replace("-", "_"), r"(?<![A-Za-z0-9_])", r"(?![A-Za-z0-9])")
    # Rows 2, 3, 6 and 8: the backticked old names, zipped with the new names.
    for r in (2, 3, 6, 8):
        old, new = ticks(rows[r][1]), ticks(rows[r][2])
        if len(old) != len(new) or not old:
            die("row %d of the name map: %r -> %r" % (r, old, new))
        if r == 8:
            old, new = zip(*sorted(zip(old, new), key=lambda p: -len(p[0])))
        for o, n in zip(old, new):
            lit(r, o, n)
        if r == 3:
            # Row 4 right after row 3: `platforms/boink` is `platforms/web`.
            o4, n4 = ticks(rows[4][1]), ticks(rows[4][2])
            lit(4, o4[1], n4[0], "", r"(?![A-Za-z0-9_-])")
        if r == 3:
            # Row 5: `<name>_shp`, a template app, is `<name>_tpl` (D5). Not the names
            # below, which say "of the web platform", "only .shp files" or the tree-sitter
            # language, not "a template".
            subs.append((5, re.compile(r"(?<![A-Za-z0-9_])(?!(?:e2e|roc_test|place|only|tree_sitter)_shp)([a-z0-9][a-z0-9_]*)_shp(?![A-Za-z0-9_])"), r"\1_tpl"))
            # The same suffix after a shell expansion: `examples/${app}_shp/`, `{todomvc,jsbench}_shp`.
            subs.append((5, re.compile(r"(?<=\})_shp(?![A-Za-z0-9_])"), "_tpl"))
        if r == 6:
            # Row 7: the `.shp` extension.
            o7, n7 = ticks(rows[7][1]), ticks(rows[7][2])
            lit(7, o7[0], n7[0], "", r"(?![A-Za-z0-9_])")
    # Row 9: what is left, one by one. Named exceptions first, then the case kept.
    for o, n in ROW9_NAMED:
        lit(9, o, n, r"(?<![A-Za-z0-9])", r"(?![A-Za-z0-9])")
    subs.append((9, re.compile(r"SHP"), "BOINK"))
    subs.append((9, re.compile(r"Shp"), "Boink"))
    subs.append((9, re.compile(r"shp"), "boink"))
    return subs


# Row 9 names that do not take the plain `boink` (see the dry-run list).
ROW9_NAMED = [
    ("addShpE2e", "addWebE2e"),  # the build step e2e-shp of D7
    ("dvui-shp", "dvui-tpl"),  # a planned CI step: the DVUI apps written as templates (D5)
    ("zed-boink-shp", "zed-boink"),  # the Zed extension crate (was zed-shpadoinkle-shp)
    ("boink-shp", "boink"),  # the Zed extension id (was shpadoinkle-shp)
]

# Guard findings that were read and kept: old names that become one new name by the
# decisions themselves. A finding not in this list stops the run.
ACCEPTED = [
    # D2 and D1: the project, the CLI and the short prefix are all `boink` (prose, comments).
    ({"shp", "shpc", "shpadoinkle"}, "boink"),
    # The language name (R4) is the project name.
    ({"Shp", "Shpadoinkle"}, "Boink"),
    # The staged copy `<app dir>/.shpc/` (row 6) and the extension `.shp` (row 7). The code
    # takes only files with the extension; `find` in a script needs `-type f`.
    ({".shp", ".shpc"}, ".boink"),
    # `--shp-test` (the app test runner flag) and the build step `shpc-test`: not one namespace.
    ({"shp-test", "shpc-test"}, "boink-test"),
    # Zed: the extension id and the language server key (`[language_servers.boink]`).
    ({"shpadoinkle-shp", "shpc"}, "boink"),
]

PROTECT = re.compile(r"roc([-_])shpadoinkle")
GUARD = "\x00REPO\\1\x00"


def rename(text, subs, log=None):
    text = PROTECT.sub(GUARD, text)
    for row, rx, new in subs:
        if log is not None and row == 9:
            for m in rx.finditer(text):
                log.append(m)
        text = rx.sub(new, text)
    return re.sub("\x00REPO(.)\x00", r"roc\1shpadoinkle", text)


def tracked():
    out = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
    return [p.decode() for p in out.split(b"\0") if p]


def skipped(path):
    return path.startswith(SKIP_PREFIX) or path in SKIP_FILES


def cmd_paths(apply):
    subs = build_map()
    moves = []
    for p in tracked():
        if skipped(p):
            continue
        q = rename(p, subs)
        if q != p:
            moves.append((p, q))
    news = {}
    for p, q in moves:
        news.setdefault(q, []).append(p)
    bad = {q: ps for q, ps in news.items() if len(ps) > 1 or os.path.exists(os.path.join(ROOT, q))}
    for p, q in moves:
        print("%s -> %s" % (p, q))
    print("# %d paths" % len(moves))
    if bad:
        for q, ps in bad.items():
            print("COLLISION %s <- %s" % (q, ps))
        sys.exit(1)
    if apply:
        for p, q in moves:
            os.makedirs(os.path.dirname(os.path.join(ROOT, q)) or ROOT, exist_ok=True)
            subprocess.run(["git", "mv", p, q], cwd=ROOT, check=True)


TOKEN = re.compile(r"\.?[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+)*")
HAS = re.compile(r"shp|Shp|SHP")


def guard(text, subs):
    """Old names of this text that become one new name, and new names it has already."""
    toks = set(TOKEN.findall(PROTECT.sub("", text)))
    to = {}
    for t in toks:
        if HAS.search(t):
            n = rename(" " + t + " ", subs).strip()
            if n != t:
                to.setdefault(n, set()).add(t)
    out = []
    for n, olds in sorted(to.items()):
        if any(olds <= acc and n == new for acc, new in ACCEPTED):
            continue
        if len(olds) > 1:
            out.append("%s <- %s" % (n, sorted(olds)))
        elif n in toks:
            out.append("%s exists already (from %s)" % (n, sorted(olds)))
    return out


def cmd_content(apply):
    subs = build_map()
    changed, problems, row9 = 0, [], {}
    for p in tracked():
        full = os.path.join(ROOT, p)
        if skipped(p):
            continue
        if os.path.islink(full):
            # A link's target is a path: the same map.
            t = os.readlink(full)
            if rename(t, subs) != t:
                changed += 1
                print("link %s: %s -> %s" % (p, t, rename(t, subs)))
                if apply:
                    os.remove(full)
                    os.symlink(rename(t, subs), full)
            continue
        if not os.path.isfile(full):
            continue
        data = open(full, "rb").read()
        if b"\0" in data or not HAS.search(data.decode("utf-8", "replace")):
            continue
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            problems.append("%s: not UTF-8, not changed" % p)
            continue
        log = []
        new = rename(text, subs, log)
        for g in guard(text, subs):
            problems.append("%s: %s" % (p, g))
        for m in log:
            s = m.string
            a = s.rfind("\n", 0, m.start()) + 1
            b = s.find("\n", m.end())
            word = re.search(r"[A-Za-z0-9_.-]*\Z", s[a:m.start()]).group() + m.group() + re.match(r"[A-Za-z0-9_.-]*", s[m.end():]).group()
            row9.setdefault(word, []).append(p)
        if new != text:
            changed += 1
            if apply:
                with open(full, "w", encoding="utf-8", newline="") as f:
                    f.write(new)
    print("# row 9 (bare shp left after rows 1 to 8): word, count, files")
    for w, ps in sorted(row9.items(), key=lambda kv: -len(kv[1])):
        print("%-40s %4d  %s" % (w, len(ps), " ".join(sorted(set(ps)))[:150]))
    print("# %d files %s" % (changed, "changed" if apply else "to change"))
    if problems:
        print("# collision guard:")
        for x in problems:
            print("GUARD " + x)
        sys.exit(1)
    print("# collision guard: empty")


def main():
    a = sys.argv[1:]
    if not a:
        die("usage: paths|content [--apply], map FILE, name TEXT")
    if a[0] == "paths":
        cmd_paths("--apply" in a)
    elif a[0] == "content":
        cmd_content("--apply" in a)
    elif a[0] == "map":
        sys.stdout.write(rename(open(a[1], encoding="utf-8").read(), build_map()))
    elif a[0] == "name":
        print(rename(a[1], build_map()))
    else:
        die("unknown command " + a[0])


if __name__ == "__main__":
    main()
