#!/usr/bin/env python3
"""The license list of libaccesskit.a, the Rust staticlib of the DVUI window host (LIC1).

    accesskit-licenses.py [--pkg DIR] STAGE           append the list to STAGE/THIRD_PARTY_LICENSES.md
                                                      and write the Rust standard library's texts
                                                      into STAGE/licenses/rust/
    accesskit-licenses.py [--pkg DIR] --verify STAGE  write nothing; fail unless STAGE's
                                                      THIRD_PARTY_LICENSES.md ends with the list
                                                      and licenses/rust/ is exactly what is written

DIR is the accesskit-c package that DVUI's build fetches (zig-pkg/*/ with accesskit.cmake; the
default). The crates are those of its `cargo tree --locked` for the Rust targets of the
libaccesskit.a files of STAGE/targets/ (x64glibc, x64mingw, arm64mac; x86_64 Linux when it has
none), normal and build dependencies (the Cargo.lock of the package pins them; the prebuilt library is a build of it), each
with its license and its license texts from the sources cargo uses. A crate whose published source
has no license file takes the texts of platforms/dvui/licenses/sources.tsv (same shape as the
Blitz one, platforms/blitz/licenses/sources.tsv; a directory may be the Blitz one). A crate without
a text, without a declared license, or a row of sources.tsv that no crate needs fails. These
checks take the crates of every target of the bundle (also arm64glibc, which has no AccessKit
yet), whatever STAGE holds, so a run for one target finds a text that another one lacks. The
Rust standard library (the library is built with it, `-Cpanic=abort`, LTO) is covered by the
license files of the Rust distribution, written to licenses/rust/ like the Blitz SDK's."""
import glob
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I leaves it out
from crate_licenses import block, graph, own_texts, read  # noqa: E402

TEXTS = "platforms/dvui/licenses"
# The Rust target of the prebuilt libaccesskit.a of each Roc target (arm64 Linux has none).
TARGETS = {"x64glibc": "x86_64-unknown-linux-gnu", "x64mingw": "x86_64-pc-windows-gnu", "arm64mac": "aarch64-apple-darwin"}
# The Rust targets whose crates must all have a text: every target of the DVUI bundle.
CHECKED = [*TARGETS.values(), "aarch64-unknown-linux-gnu"]
HEAD = "## AccessKit Rust crates"
bad = []

args = sys.argv[1:]
pkg = None
if args[:1] == ["--pkg"]:
    pkg, args = args[1], args[2:]
verify = args[:1] == ["--verify"]
args = args[1:] if verify else args
if len(args) != 1:
    sys.exit(__doc__)
stage = args[0]
if not pkg:
    found = sorted(glob.glob("zig-pkg/*/accesskit.cmake"))
    if not found:
        sys.exit("accesskit-licenses: no accesskit-c package in zig-pkg/ (zig build -Ddvui fetches it); --pkg DIR")
    pkg = os.path.dirname(found[0])
pkg = os.path.abspath(pkg)
linked = [t for t in TARGETS if os.path.isfile(os.path.join(stage, "targets", t, "libaccesskit.a"))] or ["x64glibc"]
triples = [TARGETS[t] for t in linked]
cargo = os.environ.get("CARGO") or os.path.expanduser("~/.cargo/bin/cargo")



def crates_of(rust_targets):
    try:
        return graph(cargo, pkg, rust_targets, "accesskit-licenses")
    except SystemExit:
        # The sources are not fetched yet: let cargo fetch them (the lock file pins them).
        return graph(cargo, pkg, rust_targets, "accesskit-licenses", offline=False)


every = crates_of(CHECKED)
crates = crates_of(triples)

fallback = {}
sources = f"{TEXTS}/sources.tsv"
for l in open(sources):
    if l.strip() and not l.startswith("#"):
        n, v, t = l.rstrip("\n").split("\t")
        fallback[(n, v)] = t
used = set()


def crate_texts(p):
    """The license files of a crate: its source's, else the ones sources.tsv names."""
    key, d = (p["name"], p["version"]), os.path.dirname(p["manifest_path"])
    files = own_texts(d)
    if not files and key in fallback:
        used.add(key)
        t = os.path.normpath(f"{TEXTS}/{fallback[key]}")
        files = [os.path.join(t, f) for f in sorted(os.listdir(t))] if os.path.isdir(t) else [t] if os.path.isfile(t) else []
    return files


for p, _ in every:
    name, version, d = p["name"], p["version"], os.path.dirname(p["manifest_path"])
    if not any(read(f) for f in crate_texts(p)):
        bad.append(f"{name} {version} ({p.get('license')}): no license text in {d}, and none in {sources}")
    elif not p.get("license"):
        bad.append(f"{name} {version} declares no license")
for k in fallback:
    if k not in used:
        bad.append(f"{sources}: {k[0]} {k[1]} is not in the graph, or its source has a license text now")

table, texts, names = [], {}, {}
for p, how in crates:
    name, version = p["name"], p["version"]
    numbers = []
    for f in crate_texts(p):
        key = read(f)
        if key:
            texts.setdefault(key, len(texts) + 1)
            numbers.append(texts[key])
            names.setdefault(texts[key], []).append(f"{name} {version}")
    table.append(f"| {name} | {version} | {p.get('license')} | {'yes' if how == 'linked' else 'no, builds it'} | {', '.join(str(n) for n in dict.fromkeys(numbers))} |")

rustc = os.path.join(os.path.dirname(cargo), "rustc")
sysroot = os.popen(f"{rustc} --print sysroot").read().strip()
rust = os.path.join(sysroot, "share/doc/rust")
rust_files = {"COPYRIGHT-library.html": f"{rust}/COPYRIGHT-library.html"}
if os.path.isdir(f"{rust}/licenses"):
    rust_files |= {l: f"{rust}/licenses/{l}" for l in sorted(os.listdir(f"{rust}/licenses"))}
for dest, src in rust_files.items():
    if not os.path.isfile(src):
        bad.append(f"no {src} (for licenses/rust/{dest})")
if len(rust_files) < 2:
    bad.append(f"{rust}/licenses has no texts")
if bad:
    for b in bad:
        print("accesskit-licenses:", b, file=sys.stderr)
    sys.exit(1)

version = next(p["version"] for p, _ in crates if p["name"] == "accesskit-c")
out = [f"""{HEAD}

{", ".join(f"`targets/{t}/libaccesskit.a`" for t in linked)} (AccessKit's C library, accesskit-c {version}, a Rust static library) {"holds" if len(linked) == 1 else "hold"} the code of these crates and of the Rust standard library (`std`, `core`, `alloc`, `compiler_builtins` and their dependencies: MIT OR Apache-2.0, with the licenses of the parts in `licenses/rust/COPYRIGHT-library.html` and the texts beside it). The crates are those of `cargo tree` of the package's Cargo.lock for {", ".join(f"`{t}`" for t in triples)}. "Linked" says if the crate's code is in the library; the others ran in the build (procedural macros, build scripts). A crate with a choice of licenses ("A OR B") is used here under any of them. The last column has the numbers of the crate's texts below.

| Crate | Version | License | Linked | Texts |
|---|---|---|---|---|""", *table, "\n### AccessKit license texts\n"]
for text, n in texts.items():
    out += [f"#### {n}\n\n{', '.join(dict.fromkeys(names[n]))}\n", block(text), ""]
section = "\n".join(out).rstrip("\n") + "\n"

lic = os.path.join(stage, "THIRD_PARTY_LICENSES.md")
if verify:
    rdir = os.path.join(stage, "licenses/rust")
    for dest, src in rust_files.items():
        f = os.path.join(rdir, dest)
        if not os.path.isfile(f) or open(f, "rb").read() != open(src, "rb").read():
            bad.append(f"{f} is missing or is not the Rust distribution's text")
    for extra in sorted(set(os.listdir(rdir) if os.path.isdir(rdir) else []) - set(rust_files)):
        bad.append(f"{rdir}/{extra} is not one of the Rust texts")
    text = open(lic, encoding="utf-8").read() if os.path.isfile(lic) else ""
    if not text.endswith("\n" + section):
        bad.append(f"{lic} does not end with the AccessKit crate list this script writes (a crate or a text is missing, or changed)")
    for b in bad:
        print("accesskit-licenses:", b, file=sys.stderr)
    if bad:
        sys.exit(1)
    print(f"[accesskit-licenses] {stage}: {len(table)} crates, {len(texts)} license texts", file=sys.stderr)
    sys.exit(0)

text = open(lic, encoding="utf-8").read()
if f"\n{HEAD}\n" in text:
    sys.exit(f"accesskit-licenses: {lic} has the list already")
os.makedirs(f"{stage}/licenses/rust", exist_ok=True)
for dest, src in rust_files.items():
    shutil.copyfile(src, f"{stage}/licenses/rust/{dest}")
open(lic, "w", encoding="utf-8").write(text.rstrip("\n") + "\n\n" + section)
print(f"[accesskit-licenses] {len(table)} crates, {len(texts)} license texts", file=sys.stderr)
