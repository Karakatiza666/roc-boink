"""Minimal .tbd link stubs of the macOS host, generated (MSP1, the stub probe; scripts/macos-stub-probe.sh).

Licence note. The stubs this writes hold only two kinds of text: the install names of the
libraries the host links (such as /System/Library/Frameworks/AppKit.framework/Versions/C/AppKit)
and the names of the symbols that our own code (libhost.a, and the app's executable for
libSystem) references. They are generated; no Apple file is copied and no other text of one is
kept. The Mac's SDK is read only to learn which library exports each referenced name. The
user approved shipping the reexport stubs in the macOS platform bundle (2026-12-09,
docs/BOINK_CONSOLIDATE.md REL3): scripts/release-macos.sh generates them at bundle time with
--header, never by hand, and they are never committed.

Usage:
  python3 -I scripts/macos-stub-gen.py --sdk SDK --out DIR [--layout flat|reexport]
      [--libsystem] [--scan] [--header] [--root REL]... --undefined NM_U... [--defined NM_U_DEFINED...]

  --undefined  `nm -g -j -u` listings (of libhost.a, of a linked executable); `lib.a(x.o):`
               lines and blank lines are skipped
  --defined    `nm -g -j -U` listings: their names are taken away from the undefined ones
  --layout     flat (default): one stub per root library, holding every referenced symbol of
               the root or of a library it re-exports, under the root's install name (dyld
               finds a re-exported symbol through the root); reexport: the root stub lists
               the re-exported libraries that define referenced symbols, each as another
               document of the same file under its own install name
  --libsystem  write libSystem.tbd too (install name /usr/lib/libSystem.B.dylib), for a
               targets/macos-sysroot, with the fixed names of LIBSYSTEM_FIXED
               (dyld_stub_binder); otherwise libSystem's symbols are left to roc's own stub
  --header     each stub gets the licence header (HEADER, YAML comments) after its first
               `--- !tapi-tbd` line, which must stay first: lld knows a .tbd by that start
  --root       one more root library, a path inside the SDK such as usr/lib/libiconv.tbd (the
               DVUI host's frameworks, scripts/release-dvui.sh mac-targets); repeatable, after
               the fixed roots, in the order given; its stub has the file name of the path
  --scan       a referenced symbol that no root exports (and that is not the app's: _roc_...)
               is looked up in every other .tbd of the SDK, whose library then becomes a root

Writes DIR/<stub>.tbd (TAPI v4 YAML, targets [ arm64-macos ]) and DIR/stubs.txt (per stub:
install name, bytes, symbols by kind, sha256; then the symbols no stub has). The output depends
only on the listings and the SDK's symbol tables: sorted, no paths, no times.
"""

import argparse
import hashlib
import json
import os
import re
import sys

# The roots, the libraries of platforms/macos/main.roc `arm64mac`, lowest first: a symbol goes
# to the first root that defines it itself, else to the first whose re-exports do.
ROOTS = [
    ("libSystem.tbd", "usr/lib/libSystem.tbd"),
    ("libobjc.tbd", "usr/lib/libobjc.tbd"),
    ("libswiftCore.tbd", "usr/lib/swift/libswiftCore.tbd"),
    ("libswiftDispatch.tbd", "usr/lib/swift/libswiftDispatch.tbd"),
    ("libswiftObjectiveC.tbd", "usr/lib/swift/libswiftObjectiveC.tbd"),
    ("CoreFoundation.tbd", "System/Library/Frameworks/CoreFoundation.framework/CoreFoundation.tbd"),
    ("CoreGraphics.tbd", "System/Library/Frameworks/CoreGraphics.framework/CoreGraphics.tbd"),
    ("CoreText.tbd", "System/Library/Frameworks/CoreText.framework/CoreText.tbd"),
    ("Foundation.tbd", "System/Library/Frameworks/Foundation.framework/Foundation.tbd"),
    ("QuartzCore.tbd", "System/Library/Frameworks/QuartzCore.framework/QuartzCore.tbd"),
    ("AppKit.tbd", "System/Library/Frameworks/AppKit.framework/AppKit.tbd"),
    ("UserNotifications.tbd", "System/Library/Frameworks/UserNotifications.framework/UserNotifications.tbd"),
    # Quick Look: QLPreviewPanel is of QuickLookUI, which Quartz re-exports.
    ("Quartz.tbd", "System/Library/Frameworks/Quartz.framework/Quartz.tbd"),
    ("CoreMedia.tbd", "System/Library/Frameworks/CoreMedia.framework/CoreMedia.tbd"),
    # Media: AVAudioFile and AVAudioPCMBuffer are of AVFAudio, which AVFoundation re-exports.
    ("AVFoundation.tbd", "System/Library/Frameworks/AVFoundation.framework/AVFoundation.tbd"),
]
TARGETS = {"arm64-macos", "arm64e-macos"}
# Names a generated libSystem.tbd always has: the link needs them though no object references them
# by an undefined symbol (lld's lazy binding of the stubs calls dyld_stub_binder; roc's own
# libSystem.tbd has it, and a sysroot's libSystem.tbd replaces that stub).
LIBSYSTEM_FIXED = ["dyld_stub_binder"]
KINDS = ["symbols", "weak-symbols", "thread-local-symbols", "objc-classes", "objc-eh-types", "objc-ivars"]
V5_KINDS = {"global": "symbols", "weak": "weak-symbols", "thread_local": "thread-local-symbols",
            "objc_class": "objc-classes", "objc_eh_type": "objc-eh-types", "objc_ivar": "objc-ivars"}
# The licence header of a shipped stub (--header).
HEADER = [
    "# Generated by scripts/macos-stub-gen.py of roc-boink when a platform bundle for macOS is",
    "# made, from the names that the bundle's static libraries reference. No Apple file is copied:",
    "# only the install names below and the names of the symbols our libraries reference come",
    "# from the SDK, which was read to learn which library exports each name.",
    "# Licence: UPL-1.0, as roc-boink (LICENSE at the root of the bundle).",
]
TOKEN = re.compile(r"'[^']*'|\"[^\"]*\"|[^\s,]+")


def nm_names(kind, name):
    """The symbol names (as nm prints them) of one export of a stub."""
    if kind == "objc-classes":
        return ["_OBJC_CLASS_$_" + name, "_OBJC_METACLASS_$_" + name]
    if kind == "objc-eh-types":
        return ["_OBJC_EHTYPE_$_" + name]
    if kind == "objc-ivars":
        return ["_OBJC_IVAR_$_" + name]
    return [name]


class Doc:
    def __init__(self, install):
        self.install = install
        self.exports = {}  # nm name -> (kind, stub name)
        self.reexports = []

    def add(self, kind, name):
        for n in nm_names(kind, name):
            self.exports.setdefault(n, (kind, name))


def tokens(text):
    return [t.strip("'\"") for t in TOKEN.findall(text)]


def parse_v4(text):
    docs = []
    for body in re.split(r"^---.*$", text, flags=re.M)[1:]:
        sections, cur = {}, None
        for line in body.splitlines():
            if line.strip() in ("", "...") or line.lstrip().startswith("#"):
                continue
            m = re.match(r"^([A-Za-z][\w-]*):(.*)$", line)
            if m:
                cur = m.group(1)
                sections[cur] = m.group(2) + "\n"
            elif cur:
                sections[cur] += line + "\n"
        install = tokens(sections.get("install-name", ""))
        if not install:
            continue
        doc = Doc(install[0])
        for sec in ("exports", "reexports", "reexported-libraries"):
            for item in re.split(r"^\s*-\s", sections.get(sec, ""), flags=re.M):
                kv = dict((k, tokens(v)) for k, v in re.findall(r"([A-Za-z][\w-]*):\s*\[(.*?)\]", item, re.S))
                if "targets" in kv and not TARGETS & set(kv["targets"]):
                    continue
                if sec == "reexported-libraries":
                    doc.reexports += kv.get("libraries", [])
                    continue
                for kind in KINDS:
                    for name in kv.get(kind, []):
                        doc.add(kind, name)
        docs.append(doc)
    return docs


def parse_v5(text):
    j = json.loads(text)
    docs = []
    for lib in [j.get("main_library", {})] + j.get("libraries", []):
        names = lib.get("install_names") or []
        if not names:
            continue
        doc = Doc(names[0]["name"])
        for group in lib.get("exported_symbols", []) + lib.get("reexported_symbols", []):
            if "targets" in group and not TARGETS & set(group["targets"]):
                continue
            for part in ("data", "text"):
                for key, kind in V5_KINDS.items():
                    for name in group.get(part, {}).get(key, []):
                        doc.add(kind, name)
        for r in lib.get("reexported_libraries", []):
            if "targets" in r and not TARGETS & set(r["targets"]):
                continue
            doc.reexports += r.get("names", [])
        docs.append(doc)
    return docs


def parse(path):
    text = open(path, encoding="utf-8").read()
    return parse_v5(text) if text.lstrip().startswith("{") else parse_v4(text)


class Sdk:
    def __init__(self, root):
        self.root = root
        self.by_name = {}

    def load(self, path):
        docs = parse(path)
        for d in docs:
            self.by_name.setdefault(d.install, d)
        return docs

    def find(self, install):
        """The document of an install name: from a file already read, else from the SDK file at its path."""
        if install not in self.by_name:
            rel = install.lstrip("/")
            for cand in (rel + ".tbd", os.path.splitext(rel)[0] + ".tbd"):
                p = os.path.join(self.root, cand)
                if os.path.isfile(p):
                    self.load(p)
                    break
        return self.by_name.get(install)

    def closure(self, install):
        """nm name -> (kind, stub name, defining install name), the root's own exports first, then
        its re-exports, breadth first in their order."""
        out, seen, todo = {}, set(), [install]
        while todo:
            n = todo.pop(0)
            if n in seen:
                continue
            seen.add(n)
            d = self.find(n)
            if d is None:
                continue
            for s, (kind, name) in d.exports.items():
                out.setdefault(s, (kind, name, n))
            todo += d.reexports
        return out


def names_of(files):
    out = set()
    for f in files:
        for line in open(f, encoding="utf-8"):
            s = line.strip()
            if s and not s.endswith(":"):
                out.add(s)
    return out


def scan_files(root):
    out = []
    for top in ("usr/lib", "System/Library/Frameworks"):
        base = os.path.join(root, top)
        for dirpath, dirnames, files in os.walk(base):
            dirnames.sort()
            for f in sorted(files):
                if f.endswith(".tbd"):
                    out.append(os.path.join(dirpath, f))
    return out


def render(docs, header=False):
    """TAPI v4 YAML of documents [(install, {kind: [names]}, [reexported install names])]."""
    out = []
    for install, kinds, reexp in docs:
        out.append("--- !tapi-tbd")
        if header and len(out) == 1:
            out += HEADER
        out += ["tbd-version:     4", "targets:         [ arm64-macos ]",
                "install-name:    '%s'" % install]
        if reexp:
            out += ["reexported-libraries:", "  - targets:         [ arm64-macos ]",
                    "    libraries:       [ " + ",\n                       ".join("'%s'" % r for r in reexp) + " ]"]
        if any(kinds.values()):
            out += ["exports:", "  - targets:         [ arm64-macos ]"]
            for kind in KINDS:
                names = kinds.get(kind)
                if names:
                    out.append("    %-17s[ " % (kind + ":") + ",\n                       ".join("'%s'" % n for n in names) + " ]")
    out.append("...")
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sdk", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--layout", choices=["flat", "reexport"], default="flat")
    ap.add_argument("--libsystem", action="store_true")
    ap.add_argument("--scan", action="store_true")
    ap.add_argument("--header", action="store_true")
    ap.add_argument("--root", action="append", default=[])
    ap.add_argument("--undefined", nargs="+", required=True)
    ap.add_argument("--defined", nargs="*", default=[])
    a = ap.parse_args()

    need = sorted(names_of(a.undefined) - names_of(a.defined))
    sdk = Sdk(a.sdk)
    roots = []  # (stub file name, install name)
    for stub, rel in ROOTS + [(os.path.basename(r), r) for r in a.root]:
        p = os.path.join(a.sdk, rel)
        if not os.path.isfile(p):
            sys.exit("macos-stub-gen: %s is not in the SDK" % rel)
        roots.append((stub, sdk.load(p)[0].install))

    def assign():
        closures = [(stub, inst, sdk.closure(inst)) for stub, inst in roots]
        got, left = {}, []
        for s in need:
            own = [(stub, inst, c[s]) for stub, inst, c in closures if s in c and c[s][2] == inst]
            any_ = [(stub, inst, c[s]) for stub, inst, c in closures if s in c]
            pick = (own or any_ or [None])[0]
            if pick:
                got[s] = pick
            else:
                left.append(s)
        return got, left

    got, left = assign()
    if a.libsystem:
        for s in LIBSYSTEM_FIXED:
            if s not in got:
                got[s] = ("libSystem.tbd", roots[0][1], ("symbols", s, roots[0][1]))
    extra = []
    if a.scan and [s for s in left if not s.startswith("_roc")]:
        want = set(s for s in left if not s.startswith("_roc"))
        known = set(inst for _, inst in roots)
        for p in scan_files(a.sdk):
            try:
                docs = parse(p)
            except (ValueError, UnicodeDecodeError):
                continue
            if docs and docs[0].install not in known and want & set(docs[0].exports):
                for d in docs:
                    sdk.by_name.setdefault(d.install, d)
                stub = os.path.basename(p)
                roots.append((stub, docs[0].install))
                known.add(docs[0].install)
                extra.append((stub, docs[0].install))
                want -= set(docs[0].exports)
            if not want:
                break
        got, left = assign()
        if a.libsystem:
            for s in LIBSYSTEM_FIXED:
                if s not in got:
                    got[s] = ("libSystem.tbd", roots[0][1], ("symbols", s, roots[0][1]))

    os.makedirs(a.out, exist_ok=True)
    report = ["# MSP1 stubs: layout %s, %d referenced symbols, %d in stubs" % (a.layout, len(need), len(got))]
    for stub, inst in roots:
        if stub == "libSystem.tbd" and not a.libsystem:
            n = sum(1 for v in got.values() if v[0] == stub)
            report.append("libSystem.tbd (roc's own stub, not written): %d symbols" % n)
            continue
        mine = sorted((s, v[2]) for s, v in got.items() if v[0] == stub)
        if not mine:
            report.append("%s: no referenced symbol, not written" % stub)
            continue
        groups = {}  # defining install name -> kind -> names
        for s, (_, _, (kind, name, leaf)) in sorted(got.items()):
            if got[s][0] != stub:
                continue
            key = inst if a.layout == "flat" else leaf
            groups.setdefault(key, {}).setdefault(kind, set()).add(name)
        docs = []
        leaves = sorted(k for k in groups if k != inst)
        docs.append((inst, {k: sorted(v) for k, v in groups.get(inst, {}).items()}, leaves))
        for leaf in leaves:
            docs.append((leaf, {k: sorted(v) for k, v in groups[leaf].items()}, []))
        text = render(docs, a.header)
        with open(os.path.join(a.out, stub), "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
        counts = {}
        for g in groups.values():
            for k, v in g.items():
                counts[k] = counts.get(k, 0) + len(v)
        report.append("%s: %s, %d bytes, %d referenced names (stub entries: %s), %d documents, sha256 %s" % (
            stub, inst, len(text.encode()), len(mine),
            ", ".join("%s %d" % (k, counts[k]) for k in KINDS if k in counts), len(docs),
            hashlib.sha256(text.encode()).hexdigest()))
    for stub, inst in extra:
        report.append("extra root (found by --scan): %s %s" % (stub, inst))
    report.append("not in a stub (the app's, or unknown): %d" % len(left))
    report += ["  " + s for s in left]
    with open(os.path.join(a.out, "stubs.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(report) + "\n")
    print("\n".join(report))


if __name__ == "__main__":
    main()
