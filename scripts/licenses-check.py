#!/usr/bin/env python3
"""The license files agree with the tree (scripts/release.sh runs it; run from the repo root):
licenses/joy/README.md, the one list of files taken from Joy, names one existing path per
line; each listed file that a release ships or is built from carries its notice line
(`licenses/joy`), and no other such file does; LICENSE has the holder line. A rewrite of a
listed file removes its line there and its notice line."""
import os
import re
import subprocess
import sys

bad = []
rows = [m.group(1) for m in re.finditer(r"^\| `([^`]+)` \| .* \|$", open("licenses/joy/README.md").read(), re.M)]
table = [l for l in open("licenses/joy/README.md") if l.startswith("| `")]
if len(rows) != len(table):
    bad.append("licenses/joy/README.md: a table line does not name exactly one path")
for p in rows:
    if not (os.path.isdir(p) if p.endswith("/") else os.path.isfile(p)):
        bad.append(f"licenses/joy/README.md lists {p}, which does not exist")
if len(set(rows)) != len(rows):
    bad.append("licenses/joy/README.md lists a path twice")

shipped = ["hostlib", "platforms/web", "packages/core", "packages/html", "packages/ui"]
files = [os.path.join(d, f) for r in shipped for d, _, fs in os.walk(r) for f in fs if re.search(r"\.(zig|roc|js|mjs|html|css)$", f)]
# Made from platforms/web/main.roc by zig build (zig/boink/src/flavor.zig): not a source.
made = subprocess.run(["git", "check-ignore", "--no-index", *files], capture_output=True, text=True).stdout.split()
for f in files:
    noted = "licenses/joy" in open(f).read()
    if f not in made and noted != (f in rows):
        bad.append(f"{f}: " + ("has a Joy notice but licenses/joy/README.md does not list it" if noted else "licenses/joy/README.md lists it, but it has no notice line (licenses/joy)"))

if open("LICENSE").readline() != "Copyright (c) 2026 Heorhii Bulakh and subsequent Boink authors\n":
    bad.append("LICENSE: another holder line")
if "Apache License" not in open("licenses/joy/LICENSE").read(200):
    bad.append("licenses/joy/LICENSE is not the Apache License")
notices = open("THIRD_PARTY_NOTICES.md").read()
for p in ("licenses/joy/LICENSE", "licenses/joy/README.md"):
    if rows and p not in notices:
        bad.append(f"THIRD_PARTY_NOTICES.md does not name {p}")
for b in bad:
    print("licenses-check:", b, file=sys.stderr)
sys.exit(1 if bad else 0)
