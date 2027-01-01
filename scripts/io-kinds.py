#!/usr/bin/env python3
"""Each kind of `Io.call!` has one owner. Git joins two branches that took the same free number without a conflict.

KINDS has a line for each kind: the numbers, the group of `Io.kind_group`, and the modules that own the call.
The check reads the calls with a number in packages/ and platforms/, and the tables of the hosts. It fails when
  1. a number is in two lines, or its group is not the one that `Io.kind_group` gives
  2. a module calls a kind of another owner, or a kind that has no line
  3. the file of one service in a host answers a kind of another owner, or a host answers a kind that has no line
For a new kind, take a free number, add it here and to the table in docs/gpu/DESIGN.md 5.3.

Usage: io-kinds.py [--self-test]   from the repo root (ci.sh step package-toml)
"""
import os
import re
import subprocess
import sys

KINDS = """
0        Free      main Ctx Io
1        Net       Http
2-6      Free      main Ctx Io
10-11    Stdio     main Io
12-14    Free      Ctx Io
15       Stdio     Io
16-17    Free      main Ctx Io
18       Free      Timer
19-28    Net       WebSocket
30-38    Files     File
40-41    Desktop   Clipboard
45       Desktop   Os
46       Desktop   Desktop
47       Desktop   Os
48-49    Free      Desktop main
50-56    Processes Process
57       Processes Window
58-59    Processes main
60-66    Free      Task main
70-77    Storage   Ctx Io Stored
78-79    Storage   Io
80-84    Files     Ctx Io
85-87    Files     main
90-95    Free      main
105-109  Net       Http
120-138  Free      GpuDevice Gpu Render Kit RoccoGpu
139      Free      -
140-142  Free      Worker
143-147  Free      Asset
148      Free      -
149      Free      TextRaster
150-152  Free      Worker RoccoWorker
153-156  Free      Audio
157      Free      Controls
158      Free      Facts
159      Free      Saves
160-165  Desktop   Media
166      Files     Media
167      Desktop   Media
168      Free      Media
169-179  Desktop   Media
180-182  Desktop   Notify
183-185  Desktop   Files
186-187  Desktop   Print
188      Desktop   Os
190-198  Files     Files
200      Free      Ctx Region
210-213  Net       Tcp
220-226  Files     Sqlite
230-234  Js        Js
240      Free      Worker
241      Free      Tape
"""
# The files of a host that answer the kinds of one service. The other files (HOSTS) hold kinds of all owners.
SERVICES = {
    "platforms/web/www/assets.js": "Asset", "platforms/web/www/audio.js": "Audio", "platforms/web/www/devices.js": "Controls Facts",
    "platforms/web/www/effects.js": "Js", "platforms/web/www/game.js": "Gpu Render", "platforms/web/www/gpu.js": "GpuDevice Gpu",
    "platforms/web/www/jobs.js": "Worker", "platforms/web/www/media.js": "Media", "platforms/web/www/region.js": "Region",
    "platforms/web/www/render.js": "Render", "platforms/web/www/saves.js": "Saves", "platforms/web/www/send.js": "Gpu",
    "platforms/web/www/stream.js": "Http", "platforms/web/www/tape.js": "Tape", "platforms/web/www/text.js": "TextRaster",
    "platforms/macos/engine/svc_desktop.zig": "Notify Files Print Os Region", "platforms/macos/engine/svc_folders.zig": "Files",
    "platforms/macos/engine/svc_media.zig": "Media", "platforms/macos/engine/svc_region.zig": "Region",
    "platforms/macos/engine/svc_sqlite.zig": "Sqlite", "platforms/macos/engine/svc_tcp.zig": "Tcp",
    "platforms/macos/host/Desktop.swift": "Files Print Os", "platforms/macos/host/Folders.swift": "Files",
    "platforms/macos/host/Media.swift": "Media", "platforms/macos/host/Notify.swift": "Notify",
}
HOSTS = ("platforms/web/www/runtime.js", "platforms/blitz/host/src/tasks.rs", "platforms/dvui/host/tasks.zig",
         "platforms/macos/engine/call_kinds.zig")
# Below this, a number in a host is often a status, a key or a size.
FIRST = 105

CALL = re.compile(r"(?<![\w$])(?:op|call|ws|nav|pointer)!\)?\(")
# `Await` has wait numbers of its own: 2 to 7, and 100 + the kind.
NOT_IO = ("packages/core/Await.roc", "platforms/web/Task.roc", "platforms/web/WebSocket.roc")
RANGE = re.compile(r"(\d+)(?:\s*\.\.[.=]\s*(\d+))?")
LISTS = (re.compile(r"^\s*(\d[\d\s,|.=]*)=>", re.M), re.compile(r"\bcase (\d[\d, ]*):"), re.compile(r"\[([\d, ]+)\]\.includes\(k"),
         re.compile(r"\bmatches!\(kind, ([^)]*)\)"), re.compile(r"\b(?:k|kind) ?===? ?(\d+)\b"), re.compile(r"\bconst TAKE = (\d+)"))


def span(text):
    """The numbers of `3`, `3-5`, `3...5` and `3..=5`."""
    a, _, b = re.sub(r"\s*\.\.[.=]\s*", "-", text).partition("-")
    return range(int(a), int(b or a) + 1)


def arguments(text, at):
    """The first two arguments of the call whose `(` ends at `at`."""
    out, cur, depth, quoted = [], "", 0, False
    for i in range(at, len(text)):
        c = text[i]
        if c == '"':
            quoted = not quoted
        elif not quoted and c in "([{":
            depth += 1
        elif not quoted and c in ")]}":
            depth -= 1
        if depth < 0 or (c == "," and depth == 0 and not quoted):
            out.append(cur.strip())
            cur = ""
            if depth < 0 or len(out) == 2:
                break
        else:
            cur += c
    return out


def called(text):
    """(line, kind) of each call with a number: the first of the two first arguments that is one."""
    text = re.sub(r"(?m)^[ \t]*#.*$", "", text)
    for m in CALL.finditer(text):
        for a in arguments(text, m.end()):
            found = [a] if a.isdigit() else re.findall(r"(?<![\w.])\d{2,3}(?![\w.])", a) if a.startswith("if") else []
            if found:
                yield from ((text.count("\n", 0, m.start()) + 1, int(k)) for k in found)
                break


def answered(text):
    """The kinds that the source of a host names."""
    text = re.sub(r"(?m)^[ \t]*//.*$", "", text)
    return {k for p in LISTS for m in p.finditer(text) for r in RANGE.finditer(m[1]) for k in span(r[0]) if FIRST <= k < 256}


def group_of(io_roc):
    """`Io.kind_group` as a Python function."""
    body = io_roc.split("kind_group = |kind|", 1)[1]
    arms = re.findall(r"if ([^{]+?) \{\s*(\w+)", body.split("# ----", 1)[0])
    return lambda kind: next((name for test, name in arms if eval(test, {"kind": kind})), "Free")


def check(kinds, read, files):
    owners, out, group = {}, [], group_of(read("packages/core/Io.roc"))
    for line in kinds.strip().split("\n"):
        numbers, name, *mods = line.split()
        for k in span(numbers):
            if k in owners:
                out.append(f"KINDS: {k} is in two lines: {' '.join(sorted(owners[k]))} and {' '.join(mods)}")
            owners[k] = set(mods) - {"-"}
            if group(k) != name:
                out.append(f"KINDS: {k} has the group {name}, and Io.kind_group gives {group(k)}")
    for path in files:
        if path.endswith(".roc") and path not in NOT_IO:
            mod = os.path.basename(path)[:-4]
            for line, k in called(read(path)):
                if mod not in owners.get(k, ()):
                    out.append(f"{path}:{line}: {mod} calls kind {k}, " + (f"the owner is {' '.join(sorted(owners[k])) or 'nobody yet'}" if k in owners else "which has no line in KINDS"))
        elif path in SERVICES or path in HOSTS:
            mine = set(SERVICES.get(path, "").split())
            for k in sorted(answered(read(path))):
                if k not in owners:
                    out.append(f"{path}: answers kind {k}, which has no line in KINDS")
                elif mine and not mine & owners[k]:
                    out.append(f"{path}: answers kind {k} of {' '.join(sorted(owners[k])) or 'nobody yet'}")
    for path in (*SERVICES, *HOSTS):
        if path not in files:
            out.append(f"{path}: is in SERVICES or HOSTS, and is not in the repository")
    return out


def main(argv):
    files = subprocess.run(["git", "ls-files", "packages", "platforms"], capture_output=True, text=True, check=True).stdout.split()

    def read(path):
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()

    if argv == ["--self-test"]:
        tape, io = "packages/core/Tape.roc", "packages/core/Io.roc"
        cases = [
            ("the tree", None, "", "", KINDS, 0),
            ("a call with the number of another owner", tape, "io.op!(241, 0", "io.op!(163, 0", KINDS, 1),
            ("the same, with a name before the number", "packages/core/Media.roc", "op!(io, 163,", "op!(io, 241,", KINDS, 1),
            ("a call with a number of nobody", tape, "io.op!(241, 0", "io.op!(245, 0", KINDS, 1),
            ("a service of a host with the number of another owner", "platforms/web/www/tape.js", "TAKE = 241", "TAKE = 163", KINDS, 1),
            ("a group that is not the one of Io", io, "kind >= 210", "kind >= 211", KINDS, 1),
            ("two lines for one number", None, "", "", KINDS + "163 Desktop Tape\n", 1),
        ]
        wrong = 0
        for name, path, old, new, kinds, want in cases:
            assert path is None or old in read(path), f"{name}: the text {old!r} is not in {path}"
            got = check(kinds, lambda p: read(p).replace(old, new) if p == path else read(p), files)
            if min(len(got), 1) != want:
                wrong += 1
                print(f"io-kinds self-test: FAIL {name}: {got}")
        print(f"io-kinds self-test: {len(cases) - wrong} of {len(cases)} right")
        return 1 if wrong else 0
    found = check(KINDS, read, files)
    print("\n".join(found + [f"io-kinds: {len(found)} findings"]))
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
