#!/usr/bin/env python3
"""The license files agree with the tree (scripts/release.sh runs it; run from the repo root):
licenses/joy/README.md, the one list of files taken from Joy, names one existing path per
line; each listed file that a release ships or is built from carries its notice line
(`licenses/joy`), and no other such file does; each listed example, test and script whose type
takes a comment carries one that says "changed"; LICENSE has the holder line; each row of
platforms/blitz/licenses/sources.tsv names a crate version of the Blitz host's lock file and a
license text. A rewrite of a listed file removes its line there and its notice line.
tests/release/licenses_test.py breaks each rule and wants a failure."""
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

shipped = ["hostlib", "platforms/web", "platforms/macos", "packages/core", "packages/html", "packages/ui", "packages/valid", "packages/macos", "packages/rocco"]
files = [os.path.join(d, f) for r in shipped for d, _, fs in os.walk(r) for f in fs if re.search(r"\.(zig|roc|js|mjs|html|css)$", f)]
# Made from platforms/web/main.roc by zig build (zig/boink/src/flavor.zig): not a source.
made = subprocess.run(["git", "check-ignore", "--no-index", *files], capture_output=True, text=True).stdout.split()
for f in files:
    noted = "licenses/joy" in open(f).read()
    if f not in made and noted != (f in rows):
        bad.append(f"{f}: " + ("has a Joy notice but licenses/joy/README.md does not list it" if noted else "licenses/joy/README.md lists it, but it has no notice line (licenses/joy)"))

# The examples, tests and scripts. A `.verdict` golden and a generated `.gitignore` take no comment.
no_notice = {
    "examples/todomvc_l3/www/style.css",  # Joy's file, unchanged
    # The golden tests/boink/todomvc/TodoMvc.roc has this source's hash; the two are byte-identical.
    "examples/todomvc/TodoMvc.boink",
    "examples/blitz/todomvc/TodoMvc.boink",
}
for f in subprocess.run(["git", "ls-files"], capture_output=True, text=True).stdout.splitlines():
    listed = f in rows or any(p.endswith("/") and f.startswith(p) for p in rows)
    if not listed and re.search(r"^(examples|tests/e2e)/", f) and re.search(r"\.(roc|scm|boink|html|mjs)$", f) and os.path.isfile(f) and "Parts adapted from Joy" in open(f).read():
        bad.append(f"{f}: names licenses/joy as a copy, but licenses/joy/README.md does not list it")
    if not listed or f in files or f in no_notice or not re.search(r"\.(roc|scm|boink|js|mjs|html|css|sh|py)$", f) or not os.path.isfile(f):
        continue
    if not any("licenses/joy" in l and "changed" in l for l in open(f)):
        bad.append(f"{f}: licenses/joy/README.md lists it, but no line of it names licenses/joy and says changed")

# The crates that carry no license text of their own (scripts/blitz-licenses.py).
locked = set(re.findall(r'^name = "([^"]+)"\nversion = "([^"]+)"', open("platforms/blitz/host/Cargo.lock").read(), re.M))
for l in open("platforms/blitz/licenses/sources.tsv"):
    if l.startswith("#"):
        continue
    name, version, text = l.rstrip("\n").split("\t")
    if (name, version) not in locked:
        bad.append(f"platforms/blitz/licenses/sources.tsv: {name} {version} is not in the lock file")
    if not os.path.exists("platforms/blitz/licenses/" + text):
        bad.append(f"platforms/blitz/licenses/sources.tsv: no text {text} for {name}")

# The files of the boink archive, by the table of zig/boink/licenses/README.md.
boink = re.findall(r"^\| `([^`]+)` \|", open("zig/boink/licenses/README.md").read(), re.M)
for f in boink:
    if not os.path.isfile(f):
        bad.append(f"zig/boink/licenses/README.md lists {f}, which does not exist")
for copy, source in (("zig-LICENSE", "LICENSE"), ("musl-COPYRIGHT", "lib/libc/musl/COPYRIGHT"), ("llvm-LICENSE.TXT", "lib/libunwind/LICENSE.TXT")):
    copy, source = f"zig/boink/licenses/{copy}", f"tools/zig/{source}"
    if copy not in boink:
        bad.append(f"zig/boink/licenses/README.md does not list {copy}")
    elif os.path.isfile(copy) and os.path.isfile(source) and open(copy).read() != open(source).read():
        bad.append(f"{copy} is not the pinned Zig's {source}")

if open("LICENSE").readline() != "Copyright (c) 2026 Heorhii Bulakh and subsequent Boink authors\n":
    bad.append("LICENSE: another holder line")
if "Apache License" not in open("licenses/joy/LICENSE").read(200):
    bad.append("licenses/joy/LICENSE is not the Apache License")
notices = open("THIRD_PARTY_NOTICES.md").read()
for p in ("licenses/joy/LICENSE", "licenses/joy/README.md"):
    if rows and p not in notices:
        bad.append(f"THIRD_PARTY_NOTICES.md does not name {p}")
# The macOS platform bundle ships platforms/macos/THIRD_PARTY_LICENSES.md and licenses/ (scripts/release-macos.sh).
mac = open("platforms/macos/THIRD_PARTY_LICENSES.md").read()
for p in ("licenses/joy/LICENSE", "licenses/boink/", "zig-LICENSE", "musl-COPYRIGHT", "llvm-LICENSE.TXT"):
    if p not in mac:
        bad.append(f"platforms/macos/THIRD_PARTY_LICENSES.md does not name {p}")
if subprocess.run([sys.executable, "-I", "scripts/app-notices.py", "--check"]).returncode:
    bad.append("a NOTICES.md of a platform is old: python3 -I scripts/app-notices.py --write")
for b in bad:
    print("licenses-check:", b, file=sys.stderr)
sys.exit(1 if bad else 0)
