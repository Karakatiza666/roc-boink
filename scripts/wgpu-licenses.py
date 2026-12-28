#!/usr/bin/env python3
"""The license list of libwgpu_native (wgpu-native v30.0.0-rb.1, a Rust library), for a bundle or an
app that links it (hostlib/gpu/gpu.zig; docs/design/gpu-worker-plan-008.md 3.1).

    wgpu-licenses.py --src DIR [--target T]... STAGE           append the list to STAGE/THIRD_PARTY_LICENSES.md
                                                              (made when absent)
    wgpu-licenses.py --src DIR [--target T]... --new STAGE     the same into a STAGE of its own: its
                                                              THIRD_PARTY_LICENSES.md goes first
                                                              (zig build -Dgpu wgpu-licenses)
    wgpu-licenses.py --src DIR [--target T]... --verify STAGE  write nothing; fail unless STAGE's
                                                              THIRD_PARTY_LICENSES.md ends with the list

DIR is the wgpu-native source at the tag (lazy entry wgpu_native_src of build.zig.zon; zig build
-Dgpu wgpu-licenses gives it). T is a Rust target of a linked library; the default is the eight targets
that build.zig.zon pins. The crates are those of `cargo tree --locked` of the source's Cargo.lock
(default features, as the release zips), normal and build dependencies, each with its license and
its license texts. A crate whose published source has no license text takes the text of
hostlib/gpu/licenses/sources.tsv. A crate without a text or without a declared license, or a row of
sources.tsv that no crate needs, fails. The list ends with the Rust standard library's
texts in full (scripts/wgpu_notices.py), so the one file is all that an app carries. cargo runs with RUSTUP_TOOLCHAIN=stable (the source's
rust-toolchain.toml names 1.93, which is not installed here)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I leaves it out
from crate_licenses import block, find_cargo, graph, own_texts, read  # noqa: E402
import wgpu_notices  # noqa: E402

TEXTS = "hostlib/gpu/licenses"
TARGETS = ["x86_64-unknown-linux-gnu", "aarch64-unknown-linux-gnu", "aarch64-linux-android", "x86_64-linux-android", "aarch64-apple-darwin", "aarch64-apple-ios", "aarch64-apple-ios-sim", "x86_64-pc-windows-gnu"]
HEAD = "## wgpu-native Rust crates"
# The release of the pinned zips (the source's Cargo.toml says 0.0.0; its CI sets the version).
TAG = "v30.0.0-rb.1"
bad = []

args = sys.argv[1:]
src, triples = None, []
while args[:1] in (["--src"], ["--target"]):
    if args[0] == "--src":
        src = args[1]
    else:
        triples.append(args[1])
    args = args[2:]
verify = args[:1] == ["--verify"]
new = args[:1] == ["--new"]
args = args[1:] if verify or new else args
if len(args) != 1 or not src:
    sys.exit(__doc__)
stage = args[0]
src = os.path.abspath(src)
triples = triples or TARGETS
for t in triples:
    if t not in TARGETS:
        sys.exit(f"wgpu-licenses: target {t} is not one of {', '.join(TARGETS)}")
if not os.path.isfile(os.path.join(src, "Cargo.lock")):
    sys.exit(f"wgpu-licenses: {src} has no Cargo.lock (give the wgpu-native source)")
cargo = find_cargo()
os.environ.setdefault("RUSTUP_TOOLCHAIN", "stable")

try:
    crates = graph(cargo, src, triples, "wgpu-licenses")
except SystemExit:
    # The sources are not fetched yet: let cargo fetch them (the lock file pins them).
    crates = graph(cargo, src, triples, "wgpu-licenses", offline=False)

fallback = {}
sources = f"{TEXTS}/sources.tsv"
if os.path.isfile(sources):
    for l in open(sources):
        if l.strip() and not l.startswith("#"):
            n, v, t = l.rstrip("\n").split("\t")
            fallback[(n, v)] = t
used = set()
table, texts, names = [], {}, {}
for p, how in crates:
    name, version, d = p["name"], p["version"], os.path.dirname(p["manifest_path"])
    files = own_texts(d)
    if not files and (name, version) in fallback:
        used.add((name, version))
        t = os.path.normpath(f"{TEXTS}/{fallback[(name, version)]}")
        files = [os.path.join(t, f) for f in sorted(os.listdir(t))] if os.path.isdir(t) else [t] if os.path.isfile(t) else []
    if not any(read(f) for f in files):
        bad.append(f"{name} {version} ({p.get('license')}): no license text in {d}, and none in {sources}")
        continue
    if not p.get("license"):
        bad.append(f"{name} {version} declares no license")
        continue
    numbers = []
    for f in files:
        key = read(f)
        if key:
            texts.setdefault(key, len(texts) + 1)
            numbers.append(texts[key])
            names.setdefault(texts[key], []).append(f"{name} {version}")
    table.append(f"| {name} | {version} | {p['license']} | {'yes' if how == 'linked' else 'no, builds it'} | {', '.join(str(n) for n in dict.fromkeys(numbers))} |")
graph_names = {p["name"] for p, _ in crates}
for k in fallback:
    if k not in used and (len(triples) == len(TARGETS) or k[0] in graph_names):
        bad.append(f"{sources}: {k[0]} {k[1]} is not in the graph, or its source has a license text now")

rustc = os.path.join(os.path.dirname(cargo), "rustc")
sysroot = os.popen(f"{rustc} --print sysroot").read().strip()
rust = os.path.join(sysroot, "share/doc/rust")
rust_files = {"COPYRIGHT-library.html": f"{rust}/COPYRIGHT-library.html"}
if os.path.isdir(f"{rust}/licenses"):
    rust_files |= {l: f"{rust}/licenses/{l}" for l in sorted(os.listdir(f"{rust}/licenses"))}
for dest, s in rust_files.items():
    if not os.path.isfile(s):
        bad.append(f"no {s} (for licenses/rust/{dest})")
if len(rust_files) < 2:
    bad.append(f"{rust}/licenses has no texts")
if bad:
    for b in bad:
        print("wgpu-licenses:", b, file=sys.stderr)
    sys.exit(1)

out = [f"""{HEAD}

`libwgpu_native` (wgpu-native {TAG}, the GPU library of the native hosts, a Rust library) holds the code of these crates and of the Rust standard library (`std`, `core`, `alloc`, `compiler_builtins` and their dependencies: MIT OR Apache-2.0, with the licenses of the parts in `licenses/rust/COPYRIGHT-library.html` and the texts beside it, all in full at the end of this list). The crates are those of `cargo tree` of the source's Cargo.lock for {", ".join(f"`{t}`" for t in triples)}. "Linked" says if the crate's code is in the library; the others ran in the build (procedural macros, build scripts). A crate with a choice of licenses ("A OR B") is used here under any of them. The last column has the numbers of the crate's texts below.

| Crate | Version | License | Linked | Texts |
|---|---|---|---|---|""", *table, "\n### wgpu-native license texts\n"]
for text, n in texts.items():
    out += [f"#### {n}\n\n{', '.join(dict.fromkeys(names[n]))}\n", block(text), ""]
section = "\n".join(out).rstrip("\n") + "\n\n" + wgpu_notices.section(rust_files)

lic = os.path.join(stage, "THIRD_PARTY_LICENSES.md")
if verify:
    text = open(lic, encoding="utf-8", newline="").read() if os.path.isfile(lic) else ""
    if not text.endswith(section):
        bad.append(f"{lic} does not end with the wgpu-native list this script writes (a crate or a text is missing, or changed)")
    bad += wgpu_notices.check("\n" + text)
    for b in bad:
        print("wgpu-licenses:", b, file=sys.stderr)
    if bad:
        sys.exit(1)
    print(f"[wgpu-licenses] {stage}: {len(table)} crates, {len(texts)} crate license texts, {len(rust_files)} Rust texts", file=sys.stderr)
    sys.exit(0)

os.makedirs(stage, exist_ok=True)
if new:
    if os.path.isfile(lic):
        os.remove(lic)
text = open(lic, encoding="utf-8").read() if os.path.isfile(lic) else ""
if f"\n{HEAD}\n" in "\n" + text:
    sys.exit(f"wgpu-licenses: {lic} has the list already")
open(lic, "w", encoding="utf-8", newline="").write((text.rstrip("\n") + "\n\n" if text.strip() else "") + section)
print(f"[wgpu-licenses] {len(table)} crates, {len(texts)} license texts", file=sys.stderr)
