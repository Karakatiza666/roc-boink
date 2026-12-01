#!/usr/bin/env python3
"""The license files of the Blitz SDK (scripts/package-blitz.sh runs it; run from the repo root,
after scripts/blitz.sh sources).

    blitz-licenses.py STAGE               write them into the SDK's stage directory
    blitz-licenses.py --check [SOURCES]   write nothing; SOURCES replaces sources.tsv (the test)
    blitz-licenses.py --objects FILE...   only look for the names of LGPL protocols in the files

The crates are those of `cargo tree --locked` (the host with its dev feature, x86_64 Linux, normal
and build dependencies, proc macros too), from the sources cargo builds, our patched ones included.
A crate without a license text, an embedded font that is not in FONTS, a crate of FORBIDDEN, a row of
sources.tsv that no crate needs, and a libhost.a of the stage with a name of KDE's Wayland protocols
(LGPL) in it each fail."""
import glob
import json
import os
import re
import shutil
import struct
import subprocess
import sys

HOST = "platforms/blitz/host"
TEXTS = "platforms/blitz/licenses"
PATCHES = "platforms/blitz/patches"
TARGET = "x86_64-unknown-linux-gnu"
REPO = "https://github.com/Karakatiza666/roc-boink"
OWN = {"roc-boink-blitz-host", "boink-sched"}
LICENSE_FILE = re.compile(r"^(un)?licen[sc]e|^copying|^copyright|^notice", re.I)
NOT_BUILT = re.compile(r"/(tests?|examples|benches|assets/images|testing-tools|vendored_python|\.git)(/|$)")
# The font files in the crates' sources (blitz-dom's and sctk-adwaita's are in libhost.a).
FONTS = {("blitz-dom", "assets/moz-bullet-font.otf"), ("sctk-adwaita", "src/title/Cantarell-Regular.ttf")}
# Crates that must not come back, with the reason.
FORBIDDEN = {"wayland-protocols-plasma": "its bindings are generated from LGPL protocol files (platforms/blitz/patches/winit_wayland/)"}
# The interface names of KDE's protocols: wayland-scanner writes each into the bindings, as symbols
# and as the string the server is asked for.
KDE = re.compile(rb"(?:org_kde|zkde|(?<![A-Za-z0-9_])kde)_[a-z][a-z0-9_]*")

bad = []


def kde_names(path):
    with open(path, "rb") as f:
        return sorted({m.decode() for m in KDE.findall(f.read())})


if sys.argv[1:2] == ["--objects"]:
    found = {f: kde_names(f) for f in sys.argv[2:]}
    for f, names in found.items():
        print(f"blitz-licenses: {f}: names of KDE's protocols (LGPL): {', '.join(names) or 'none'}", file=sys.stderr)
    sys.exit(1 if any(found.values()) or not found else 0)

cargo = os.environ.get("CARGO") or os.path.expanduser("~/.cargo/bin/cargo")


def run(*args):
    r = subprocess.run(args, cwd=HOST, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"blitz-licenses: {' '.join(args)}: {r.stderr.strip()[-600:]}")
    return r.stdout


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().strip("\n")


def font_text(path):
    """The copyright and license records of a font's name table."""
    d = open(path, "rb").read()
    out = {}
    for i in range(struct.unpack(">H", d[4:6])[0]):
        tag, _, at, _ = struct.unpack(">4sIII", d[12 + 16 * i:28 + 16 * i])
        if tag != b"name":
            continue
        _, count, strings = struct.unpack(">HHH", d[at:at + 6])
        for k in range(count):
            plat, _, _, name, length, off = struct.unpack(">6H", d[at + 6 + 12 * k:at + 18 + 12 * k])
            if name in (0, 13):
                s = d[at + strings + off:at + strings + off + length]
                out[name] = s.decode("utf-16-be" if plat in (0, 3) else "latin1").replace("\r\n", "\n").replace("\r", "\n")
    return "\n\n".join(out[k] for k in sorted(out))


def graph():
    """[(package of cargo metadata, 'linked' or 'build')], by name."""
    common = ["--locked", "--offline", "--features", "dev"]
    tree = [cargo, "tree", *common, "--target", TARGET, "--prefix", "none", "--no-dedupe", "--format", "{p}"]

    def keys(edges):
        out = set()
        for l in run(*tree, "-e", edges).splitlines():
            m = re.match(r"^(\S+) v(\S+)((?: \([^)]*\))*)$", l)
            if not m:
                sys.exit(f"blitz-licenses: cargo tree printed {l!r}")
            path = [p for p in re.findall(r"\(([^)]*)\)", m[3]) if p.startswith("/")]
            out.add((m[1], m[2], path[0] if path else None))
        return out

    linked, all_ = keys("normal,no-proc-macro"), keys("normal,build")
    meta = json.loads(run(cargo, "metadata", "--format-version", "1", "--filter-platform", TARGET, *common))
    found = {}
    for p in meta["packages"]:
        d = os.path.dirname(p["manifest_path"])
        found[(p["name"], p["version"], None if p["source"] else d)] = p
    for n, v, _ in sorted(all_, key=str):
        if n in FORBIDDEN:
            sys.exit(f"blitz-licenses: {n} {v} is in the host's graph: {FORBIDDEN[n]}")
    missing = [k for k in all_ if k not in found]
    if missing:
        sys.exit(f"blitz-licenses: not in cargo metadata: {missing}")
    return [(found[k], "linked" if k in linked else "build") for k in sorted(all_, key=lambda k: (k[0], k[1], k[2] or ""))]


def own_texts(d):
    """The license files of a crate's source: its own, the nested ones (third-party code in it), and
    for a crate of a checked out repository (Blitz) those of the repository."""
    out = [os.path.join(d, f) for f in sorted(os.listdir(d)) if LICENSE_FILE.match(f) and os.path.isfile(os.path.join(d, f))]
    if not out:
        up = d
        while "/blitz-src/" in up and not os.path.isdir(os.path.join(up, ".git")):
            up = os.path.dirname(up)
        if up.endswith("/blitz-src") or os.path.isdir(os.path.join(up, ".git")):
            out = [os.path.join(up, f) for f in sorted(os.listdir(up)) if LICENSE_FILE.match(f)]
    for at, _, fs in os.walk(d):
        if at == d or NOT_BUILT.search(at[len(d):]):
            continue
        out += [os.path.join(at, f) for f in sorted(fs) if LICENSE_FILE.match(f) and not re.search(r"\.(rs|py|c|h)$", f)]
    return out


args = sys.argv[1:]
check = args[:1] == ["--check"]
if not args:
    sys.exit(__doc__)
sources = args[1] if check and len(args) > 1 else f"{TEXTS}/sources.tsv"
fallback = {}
for l in open(sources):
    if not l.startswith("#"):
        n, v, t = l.rstrip("\n").split("\t")
        fallback[(n, v)] = t

lock = open(f"{HOST}/Cargo.lock").read()
checksums = {(n, v): c for n, v, c in re.findall(r'^name = "([^"]+)"\nversion = "([^"]+)"\nsource = [^\n]*\nchecksum = "([^"]+)"', lock, re.M)}
locked = set(re.findall(r'^name = "([^"]+)"\nversion = "([^"]+)"', lock, re.M))
patched = {}  # crate -> (directory of patches, sha256): the crates.io crates with a patch series
for d in sorted(os.listdir(PATCHES)):
    s = f"{PATCHES}/{d}/source"
    if os.path.isfile(s):
        name, version, sha = [l for l in open(s).read().splitlines() if l and not l.startswith("#")][0].split()
        patched[name] = d
        checksums[(name, version)] = sha
blitz_rev = re.search(r'^blitz-dom = \{ git = "[^"]*", rev = "([0-9a-f]+)"', open(f"{HOST}/Cargo.toml").read(), re.M)[1]

table, mpl, used, texts, names = [], [], set(), {}, {}
crates = graph()
for p, how in crates:
    name, version, d = p["name"], p["version"], os.path.dirname(p["manifest_path"])
    if name in OWN:
        continue
    if (name, version) not in locked:
        bad.append(f"{name} {version} is not in the lock file")
    files = own_texts(d)
    if not p["source"] and name not in patched and "/blitz-src/" not in d:
        bad.append(f"{name} {version}: a path crate that is neither ours, Blitz's nor a patched one")
    if not files and (name, version) in fallback:
        used.add((name, version))
        t = f"{TEXTS}/{fallback[(name, version)]}"
        files = [os.path.join(t, f) for f in sorted(os.listdir(t))] if os.path.isdir(t) else [t] if os.path.isfile(t) else []
    if not any(read(f) for f in files):
        bad.append(f"{name} {version} ({p.get('license')}): no license text in {d}, and none in {sources}")
        continue
    spdx = p.get("license")
    if not spdx:
        bad.append(f"{name} {version} declares no license")
        continue
    numbers = []
    for f in files:
        key = read(f)
        if key and key not in texts:
            texts[key] = len(texts) + 1
        if key:
            numbers.append(texts[key])
            names.setdefault(texts[key], []).append(f"{name} {version}")
    note = " (patched)" if name in patched or "/blitz-src/" in d else ""
    table.append(f"| {name}{note} | {version} | {spdx} | {'yes' if how == 'linked' else 'no, builds it'} | {', '.join(str(n) for n in dict.fromkeys(numbers))} |")
    if "MPL-2.0" in spdx and " OR " not in spdx:
        sha = checksums.get((name, version))
        if not sha:
            bad.append(f"{name} {version}: MPL-2.0, but no checksum of its source")
        rev = ""
        vcs = os.path.join(d, ".cargo_vcs_info.json")
        if os.path.isfile(vcs) and p.get("repository"):
            rev = f"; {p['repository']} at commit {json.load(open(vcs))['git']['sha1']}"
        pat = f", with the patches of `licenses/blitz-patches/{patched[name]}/`" if name in patched else ""
        mpl.append(f"- {name} {version}: https://static.crates.io/crates/{name}/{name}-{version}.crate (SHA-256 `{sha}`){rev}{pat}")
    for at, _, fs in os.walk(d):
        if not NOT_BUILT.search(at[len(d):]):
            for f in fs:
                rel = os.path.relpath(os.path.join(at, f), d)
                if re.search(r"\.(ttf|otf|ttc|woff2?)$", f, re.I) and (name, rel) not in FONTS:
                    bad.append(f"{name} {version} has a font that FONTS does not list: {rel}")
for k in fallback:
    if k not in used:
        bad.append(f"{sources}: {k[0]} {k[1]} is not in the host's graph, or its source has a license text now")

rust = os.path.join(run(os.path.join(os.path.dirname(cargo), "rustc"), "--print", "sysroot").strip(), "share/doc/rust")
zig = "tools/zig"
glibc = f"{zig}/lib/libc/glibc"
whole = {  # files that the SDK ships as they are
    "LICENSE": "LICENSE",
    "THIRD_PARTY_NOTICES.md": "THIRD_PARTY_NOTICES.md",
    "licenses/joy/LICENSE": "licenses/joy/LICENSE",
    "licenses/joy/README.md": "licenses/joy/README.md",
    "licenses/rust/COPYRIGHT-library.html": f"{rust}/COPYRIGHT-library.html",
    "licenses/glibc/LICENSES": f"{glibc}/LICENSES",
    "licenses/noto-sans/OFL.txt": f"{HOST}/fonts/OFL.txt",
    "licenses/tailwindcss/LICENSE": f"{TEXTS}/tailwindcss-4.3.5/LICENSE",
    "licenses/MPL-2.0.txt": f"{TEXTS}/MPL-2.0.txt",
    "licenses/LGPL-2.1.txt": f"{TEXTS}/LGPL-2.1.txt",
}
whole |= {f"licenses/boink/{f}": f"zig/boink/licenses/{f}" for f in ("README.md", "zig-LICENSE", "musl-COPYRIGHT", "llvm-LICENSE.TXT")}
for l in sorted(os.listdir(f"{rust}/licenses")) if os.path.isdir(f"{rust}/licenses") else []:
    whole[f"licenses/rust/{l}"] = f"{rust}/licenses/{l}"
for dest, src in whole.items():
    if not os.path.isfile(src):
        bad.append(f"no {src} (for {dest})")
by_name = {p["name"]: os.path.dirname(p["manifest_path"]) for p, _ in crates}
cantarell = font_text(os.path.join(by_name["sctk-adwaita"], "src/title/Cantarell-Regular.ttf"))
ofl = read(f"{HOST}/fonts/OFL.txt")
ofl = ofl[ofl.index("-----"):]
if "Copyright" not in cantarell or "SIL Open Font License, Version 1.1" not in cantarell or "PERMISSION & CONDITIONS" not in ofl:
    bad.append("Cantarell (sctk-adwaita): its name table has no copyright line or does not name the OFL, or OFL.txt has no text")
# The LGPL protocol file of a linked crate: its interfaces are names that the check of the objects
# knows (its positive control), and no object has one.
lgpl_xml = os.path.join(by_name["wayland-protocols-misc"], "protocols/server-decoration.xml")
interfaces = re.findall(r'<interface +name="([^"]+)"', read(lgpl_xml))
if "LGPL" not in read(lgpl_xml) or not interfaces or not all(KDE.fullmatch(i.encode()) for i in interfaces):
    bad.append(f"{lgpl_xml}: not the LGPL file with interfaces that KDE matches: {interfaces}")
for at, _, fs in (w for p, how in crates if how == "linked" for w in os.walk(os.path.dirname(p["manifest_path"]))):
    for f in fs:
        path = os.path.join(at, f)
        if f.endswith(".xml") and path != lgpl_xml and re.search(r"\bL?GPL|General Public", read(path)):
            bad.append(f"{path}: a protocol file under the (L)GPL in a linked crate")
if not check:
    libs = glob.glob(f"{glob.escape(args[0])}/platforms/blitz/targets/**/libhost.a", recursive=True)
    if not libs:
        bad.append(f"no libhost.a in {args[0]}")
    for f in libs:
        names_in = kde_names(f)
        if names_in:
            bad.append(f"{f} has names of KDE's protocols (LGPL): {', '.join(names_in)}")
exception = read(f"{glibc}/csu/abi-note.S").split("*/")[0].lstrip("/* ")
if "unlimited" not in exception:
    bad.append("glibc's csu/abi-note.S has no linking exception")

if bad:
    for b in bad:
        print("blitz-licenses:", b, file=sys.stderr)
    sys.exit(1)
graph_names = {(p["name"], p["version"]) for p, _ in crates}
summary = f"{len(table)} crates, {len(texts)} license texts; {len(locked - graph_names)} packages of the lock file are for other targets or tests and not in this build"
print("[blitz-licenses]", summary, file=sys.stderr)
if check:
    sys.exit(0)

stage = args[0]
for dest, src in whole.items():
    os.makedirs(os.path.dirname(f"{stage}/{dest}"), exist_ok=True)
    shutil.copyfile(src, f"{stage}/{dest}")
shutil.copytree(PATCHES, f"{stage}/licenses/blitz-patches")


def block(text):
    fence = "`" * max(3, 1 + max((len(m) for m in re.findall(r"`+", text)), default=0))
    return f"{fence}\n{text}\n{fence}"


out = [f"""# Third-party licenses

The licenses of the code in this SDK and in an executable built with it. Boink's own code is under the Universal Permissive License 1.0 (`LICENSE`). `THIRD_PARTY_NOTICES.md` covers what Boink's own source took from other projects (Joy, `licenses/joy/`) and the `boink` command; this file covers the prebuilt host. When you ship an executable built with this SDK, ship these files with it: `LICENSE`, `THIRD_PARTY_NOTICES.md`, `THIRD_PARTY_LICENSES.md` and `licenses/`.

| Part | It contains | Texts |
|---|---|---|
| `platforms/blitz/targets/*/libhost.a` | Boink's host and engine | `LICENSE` |
| | Code adapted from Joy (Apache-2.0) | `licenses/joy/` |
| | The Rust crates below | "License texts" below |
| | The Rust standard library (MIT OR Apache-2.0, and its own dependencies) | `licenses/rust/` |
| | The Zig standard library and compiler_rt (MIT; parts ported from musl, MIT, and LLVM compiler-rt, Apache-2.0 WITH LLVM-exception) | `licenses/boink/` (`zig-LICENSE`, `musl-COPYRIGHT`, `llvm-LICENSE.TXT`) |
| | Noto Sans Regular and Bold, Latin subsets (OFL-1.1) | `licenses/noto-sans/` |
| | Cantarell Regular, in sctk-adwaita (OFL-1.1) | "Cantarell" below |
| | Mozilla's CA root certificates, in webpki-root-certs (CDLA-Permissive-2.0) | "License texts", webpki-root-certs |
| | The shaders of Vello (Apache-2.0 OR MIT, or the Unlicense), wgpu and naga (MIT OR Apache-2.0) | "License texts", vello_shaders, wgpu, wgpu-core, naga |
| | Blitz's default style sheet, from Firefox (MPL-2.0), with the Mozilla Bullet font in it | `licenses/MPL-2.0.txt`, "Source code under the MPL" |
| `targets/*/libunwind.a` | LLVM libunwind, and `gcc_personality_v0` of LLVM compiler-rt, built by Zig (Apache-2.0 WITH LLVM-exception) | `licenses/boink/llvm-LICENSE.TXT` |
| `targets/*/Scrt1.o`, `libc_nonshared.a` | Start code and wrappers of the GNU C Library (LGPL-2.1-or-later with the exception below) | "GNU C Library" below, `licenses/glibc/`, `licenses/LGPL-2.1.txt` |
| `targets/*/*.so.*` | Stub libraries: symbol tables made by Zig. An executable uses the system's GNU C Library at run time | none |
| `bin/boink` | Boink, the Zig standard library and compiler_rt. No libc, no Rust, no tree-sitter | `licenses/boink/`, `THIRD_PARTY_NOTICES.md` |
| `packages/`, `examples/` | Roc modules; code adapted from Joy (Apache-2.0) | `licenses/joy/` |
| `examples/blitz/tw.css` | Output of Tailwind CSS 4.3.5 (MIT) | `licenses/tailwindcss/` |
| An executable that `roc build` makes | all of `libhost.a`, `libunwind.a`, `Scrt1.o`, `libc_nonshared.a`, and the Roc builtins (UPL-1.0) | the texts above; `THIRD_PARTY_NOTICES.md`, "Roc" |

No code from KDE's Wayland protocol files (LGPL-2.1-or-later) is in `libhost.a`. Boink's winit-wayland does not use wayland-protocols-plasma (`licenses/blitz-patches/winit_wayland/`). One linked crate, wayland-protocols-misc (MIT), has such a file in its source, `protocols/server-decoration.xml`, with the interfaces {', '.join(f'`{i}`' for i in interfaces)}. No name that starts with `org_kde_`, `zkde_` or `kde_` is in a `libhost.a` of this SDK: the packaging searches the bytes of each one for them and fails on a hit, and generated code has the name of its interface in it.

A crate with a choice of licenses ("A OR B") is used here under any of them.

## Source code under the MPL

These parts are under the Mozilla Public License 2.0 (`licenses/MPL-2.0.txt`). Their source code is at these addresses. The patches are in this archive and in {REPO} under `{PATCHES}/`, at the tag of this release.
""", *mpl, f"- Blitz's default style sheet (`packages/blitz-dom/assets/default.css`): https://github.com/DioxusLabs/blitz at commit {blitz_rev}, with the patches of `licenses/blitz-patches/blitz/`", f"""
## Patched crates

Boink builds these with changes: Blitz (blitz-dom, blitz-html, blitz-paint, blitz-traits, accesskit_xplat, stylo_taffy, debug_timer: https://github.com/DioxusLabs/blitz at commit {blitz_rev}, `licenses/blitz-patches/blitz/`) and {', '.join(f'{n} (`licenses/blitz-patches/{d}/`)' for n, d in sorted(patched.items()))}. Each directory's `series` is the order of its patches, and its `README.md` says what they change.

## Rust crates

From `cargo tree` of the host's lock file. "Linked" says if the crate's code is in `libhost.a`; the others ran in the build (procedural macros, build scripts). The last column has the numbers of the crate's texts below.

| Crate | Version | License | Linked | Texts |
|---|---|---|---|---|""", *table, "\n## Cantarell\n\nThe copyright and license records of the font file (they name the OFL 1.1), and the text of that license.\n", block(cantarell + "\n\n" + ofl), "\n## GNU C Library\n\nThe notice of the start code (`csu/abi-note.S`; `start-2.33.S`, `elf-init-2.33.c`, the stat and mknod wrappers, `atexit.c`, `at_quick_exit.c`, `pthread_atfork.c` and `stack_chk_fail_local.c` give the same permission). `csu/init.c`, one constant in `Scrt1.o`, has the LGPL-2.1-or-later notice without it. The source is in Zig (https://ziglang.org), `lib/libc/glibc/`.\n", block(exception), "\n## License texts\n"]
for text, n in texts.items():
    out += [f"### {n}\n\n{', '.join(dict.fromkeys(names[n]))}\n", block(text), ""]
open(f"{stage}/THIRD_PARTY_LICENSES.md", "w").write("\n".join(out).rstrip("\n") + "\n")
