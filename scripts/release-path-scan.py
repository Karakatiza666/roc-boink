#!/usr/bin/env python3
"""Scan a release for build-machine paths: python3 -I scripts/release-path-scan.py RELEASE_DIR [ROOT]

Every asset of RELEASE_DIR (.tar.zst, .tar.gz, .tgz, .vsix and .zip) is extracted into a temporary
directory under ROOT/.tmp (ROOT: the repository, by default the one of this script). The raw bytes of
every file are scanned, and so are the name and the bytes of every member of an ar archive (GNU and
BSD formats, long names included; an archive inside an archive is scanned too). A match prints

    FAIL asset / path / member: pattern

and the exit status is 1. Patterns: the build root (ROOT) and $HOME; /home/<name>/, /Users/<name>/,
/home/runner/, D:\\a\\ and D:/a/ (the GitHub runners); .zig-cache/o/, zig-global-cache/o/ and
zig-global/ (Zig's cache paths and its temporary object names); an absolute .cargo/registry/src/
(a Rust panic location without --remap-path-prefix).

A remapped path (/boink/..., /cargo/registry/src/..., /rustup/...) matches no pattern. The
allowlist (ALLOW) names the content that must keep one, each entry with its reason: a match inside
a match of the entry's text, in a file of the entry's asset and path, is not a finding.
"""
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile

# (asset regex, path regex, text regex): see the docstring.
ALLOW = [
    # libaccesskit.a is AccessKit's prebuilt release library (accesskit-c, lib/linux/x86_64/static/,
    # from the zig-pkg dependency of DVUI); no build here makes it. Its Rust panic locations name
    # the crates' sources on AccessKit's own CI runner. The bytes are the same in every release (the
    # dependency's hash pins them), and they name no machine of ours.
    (r"roc-boink-dvui-platform(-.*)?\.tar\.zst", r"(^|/)targets/x64glibc/libaccesskit\.a$",
     rb"/home/runner/\.cargo/registry/src/index\.crates\.io-[0-9a-f]+/"),
]


def patterns(root, home):
    pats = []
    for name, lit in (("build root", root), ("$HOME", home)):
        if lit and lit != "/":
            pats.append((name, re.compile(re.escape(lit.rstrip("/").encode()) + rb"(?=[/\\\0\"' ]|$)")))
    pats += [
        ("/home/<name>/", re.compile(rb"/home/[A-Za-z0-9._-]+/")),
        ("/Users/<name>/", re.compile(rb"/Users/[A-Za-z0-9._-]+/")),
        ("D:\\a\\", re.compile(rb"[Dd]:\\\\?a\\")),
        ("D:/a/", re.compile(rb"[Dd]:/a/")),
        (".zig-cache/o/", re.compile(rb"\.zig-cache[/\\]o[/\\]")),
        ("zig-global-cache/o/", re.compile(rb"zig-global-cache[/\\]o[/\\]")),
        ("zig-global/", re.compile(rb"zig-global[/\\]")),
        ("absolute .cargo/registry/src/", re.compile(rb"[/\\]\.cargo[/\\]registry[/\\]src[/\\]")),
    ]
    return pats


def ar_members(data):
    """(name, body) of every member of a GNU or BSD ar archive; the symbol tables are skipped."""
    at, longnames, n = 8, b"", 0
    while at + 60 <= len(data):
        hdr = data[at:at + 60]
        if hdr[58:60] != b"`\n":
            raise ValueError("bad ar header at %d" % at)
        name = hdr[:16].rstrip(b" ")
        size = int(hdr[48:58].strip() or b"0")
        body = data[at + 60:at + 60 + size]
        at += 60 + size + (size & 1)
        if name == b"//":
            longnames = body
            continue
        if name in (b"/", b"/SYM64/", b"__.SYMDEF", b"__.SYMDEF SORTED", b"__.SYMDEF_64", b"__.SYMDEF_64 SORTED"):
            continue
        if name.startswith(b"#1/"):  # BSD: the name is the first N bytes of the body.
            k = int(name[3:])
            name, body = body[:k].rstrip(b"\0"), body[k:]
            if name.startswith(b"__.SYMDEF"):
                continue
        elif name.startswith(b"/") and name[1:].isdigit():  # GNU long name.
            off = int(name[1:])
            end = min(i for i in (longnames.find(b"\n", off), longnames.find(b"\0", off), len(longnames)) if i >= 0)
            name = longnames[off:end]  # "/\n"-terminated (GNU) or NUL-terminated (COFF).
        name = name.rstrip(b"/")
        n += 1
        yield "%d:%s" % (n, name.decode("utf-8", "replace")), name, body


class Scan:
    def __init__(self, pats):
        self.pats, self.fails, self.files = pats, [], 0

    def bytes(self, asset, path, member, data):
        allowed = [m.span() for a, p, t in ALLOW if re.fullmatch(a, asset) and re.search(p, path)
                   for m in re.finditer(t, data)]
        for pname, rx in self.pats:
            ms = [m for m in rx.finditer(data) if not any(s <= m.start() and m.end() <= e for s, e in allowed)]
            if ms:
                m = ms[0]
                ctx = data[max(0, m.start() - 20):m.end() + 40].decode("latin-1")
                ctx = "".join(c if c.isprintable() else "." for c in ctx)
                self.fails.append("FAIL %s / %s / %s: %s (%d matches; e.g. ...%s...)" % (
                    asset, path, member or "-", pname, len(ms), ctx))

    def blob(self, asset, path, data, member=""):
        self.files += 1
        if data[:8] == b"!<arch>\n":
            try:
                members = list(ar_members(data))
            except (ValueError, IndexError) as e:
                self.fails.append("FAIL %s / %s / %s: unreadable ar archive (%s)" % (asset, path, member or "-", e))
                return
            for label, name, body in members:
                sub = (member + "/" if member else "") + label
                self.bytes(asset, path, sub + " (member name)", name)
                self.blob(asset, path, body, sub)
            return
        self.bytes(asset, path, member, data)


def extract(asset, dest):
    """Extract ASSET into DEST; False when it is not an archive this scan reads."""
    name = os.path.basename(asset)
    if name.endswith(".tar.zst"):
        raw = subprocess.run(["zstd", "-dcq", asset], check=True, stdout=subprocess.PIPE).stdout
        with tarfile.open(fileobj=io.BytesIO(raw)) as t:
            t.extractall(dest, filter="data")
    elif name.endswith((".tar.gz", ".tgz")):
        with tarfile.open(asset) as t:
            t.extractall(dest, filter="data")
    elif name.endswith((".zip", ".vsix")):
        with zipfile.ZipFile(asset) as z:
            z.extractall(dest)
    else:
        return False
    return True


def main():
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    rel = os.path.abspath(sys.argv[1])
    root = os.path.abspath(sys.argv[2] if len(sys.argv) == 3 else os.path.join(os.path.dirname(__file__), ".."))
    scan = Scan(patterns(root, os.environ.get("HOME", "")))
    tmp_base = os.path.join(root, ".tmp")
    os.makedirs(tmp_base, exist_ok=True)
    work = tempfile.mkdtemp(prefix="path-scan.", dir=tmp_base)
    assets = 0
    try:
        for name in sorted(os.listdir(rel)):
            src = os.path.join(rel, name)
            if not os.path.isfile(src):
                continue
            dest = os.path.join(work, name)
            if not extract(src, dest):
                scan.blob(name, ".", open(src, "rb").read())
                continue
            assets += 1
            for d, dirs, files in os.walk(dest):
                dirs.sort()
                for f in sorted(files):
                    p = os.path.join(d, f)
                    if os.path.islink(p) or not os.path.isfile(p):
                        continue
                    scan.blob(name, os.path.relpath(p, dest), open(p, "rb").read())
    finally:
        shutil.rmtree(work, ignore_errors=True)
    # At most 3 lines for one file and pattern (a MinGW library has hundreds of members).
    seen = {}
    for line in scan.fails:
        key = (line.split(" / ")[0], line.split(" / ")[1], line.split(": ")[-1].split(" (")[0])
        seen[key] = seen.get(key, 0) + 1
        if seen[key] <= 3:
            print(line)
    for key, n in seen.items():
        if n > 3:
            print("%s / %s / %d more members: %s" % (key[0], key[1], n - 3, key[2]))
    print("[release-path-scan] %s: %d archives, %d files and members scanned, %d findings" % (
        rel, assets, scan.files, len(scan.fails)), file=sys.stderr)
    sys.exit(1 if scan.fails else 0)


if __name__ == "__main__":
    main()
