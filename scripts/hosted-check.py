#!/usr/bin/env python3
"""Check that a host defines every hosted function of its platform.

Usage: hosted-check.py <platform main.roc> <host object or archive>...

The names are the keys of the `hosted { ... }` block of main.roc ("roc_settle": ...).
A host file is a wasm object (the web host: the symbol table of its "linking" section)
or a native object or archive (desktop libhost.a, the DVUI host object: `nm -g
--defined-only`). Each name must be a global symbol that some host file defines. An app
links only the hosted functions it calls, so a host that lacks one builds every app that
does not call it (AW1 declared `roc_settle` before any host defined it); this check fails
at the host build instead.
"""
import re
import subprocess
import sys


def hosted_names(main_roc):
    src = open(main_roc, encoding="utf-8").read()
    m = re.search(r"^\s*hosted\s*\{(.*?)^\s*\}", src, re.S | re.M)
    if not m:
        sys.exit(f"hosted-check: no hosted block in {main_roc}")
    return re.findall(r'"(\w+)"\s*:', m.group(1))


def leb(b, i):
    n = shift = 0
    while True:
        x = b[i]
        i += 1
        n |= (x & 0x7F) << shift
        shift += 7
        if x < 0x80:
            return n, i


def wasm_defined(path):
    """The global symbols a wasm object defines (tool-conventions Linking.md, version 2)."""
    b = open(path, "rb").read()
    if b[:4] != b"\0asm":
        sys.exit(f"hosted-check: {path} is not wasm")
    out, i = set(), 8
    while i < len(b):
        sid, i = b[i], i + 1
        size, i = leb(b, i)
        end = i + size
        if sid == 0:
            nlen, j = leb(b, i)
            if b[j : j + nlen] == b"linking":
                j += nlen
                j += 1  # version
                while j < end:
                    sub, j = b[j], j + 1
                    slen, j = leb(b, j)
                    send = j + slen
                    if sub == 8:  # WASM_SYMBOL_TABLE
                        count, j = leb(b, j)
                        for _ in range(count):
                            kind, j = b[j], j + 1
                            flags, j = leb(b, j)
                            undefined = flags & 0x10
                            name = None
                            if kind in (0, 2, 4, 5):  # function, global, tag, table
                                _, j = leb(b, j)
                                if not undefined or flags & 0x40:
                                    ln, j = leb(b, j)
                                    name, j = b[j : j + ln].decode(), j + ln
                            elif kind == 1:  # data
                                ln, j = leb(b, j)
                                name, j = b[j : j + ln].decode(), j + ln
                                if not undefined:
                                    for _ in range(3):
                                        _, j = leb(b, j)
                            elif kind == 3:  # section
                                _, j = leb(b, j)
                            if name and not undefined and not flags & 0x2:  # not local
                                out.add(name)
                    j = send
        i = end
    return out


def elf_defined(path):
    r = subprocess.run(["nm", "-g", "--defined-only", path], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"hosted-check: nm {path}: {r.stderr.strip()}")
    names = {line.split()[-1] for line in r.stdout.splitlines() if len(line.split()) >= 3}
    # Mach-O names start with "_".
    return names | {n[1:] for n in names if n.startswith("_")}


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    names = hosted_names(sys.argv[1])
    defined = set()
    for f in sys.argv[2:]:
        defined |= wasm_defined(f) if f.endswith(".wasm") else elf_defined(f)
    missing = [n for n in names if n not in defined]
    if missing:
        sys.exit(f"hosted-check: {' '.join(sys.argv[2:])} defines no {', '.join(missing)} (hosted in {sys.argv[1]})")
    print(f"hosted-check: {' '.join(sys.argv[2:])}: all {len(names)} hosted functions of {sys.argv[1]}")


main()
