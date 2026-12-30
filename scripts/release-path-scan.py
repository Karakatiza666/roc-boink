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
    # libaccesskit.a is AccessKit's prebuilt release library, accesskit-c 0.23.0
    # (https://github.com/AccessKit/accesskit-c/releases/download/0.23.0/accesskit-c-0.23.0.zip,
    # lib/<platform>/static/libaccesskit.a, the zig-pkg dependency of DVUI); no build here makes
    # it. Its Rust panic locations name the crates' sources on AccessKit's own CI runners (Linux
    # for the Linux and Windows libraries, macOS for the macOS one). The file must be that
    # library for its target (ACCESSKIT below: check_accesskit proves it), else the scan fails.
    (r"roc-boink-dvui-platform(-.*)?\.tar\.zst", r"(^|/)targets/(?!arm64mac/)[^/]+/libaccesskit\.a$",
     rb"/home/runner/\.cargo/registry/src/index\.crates\.io-[0-9a-f]+/"),
    (r"roc-boink-dvui-platform(-.*)?\.tar\.zst", r"(^|/)targets/arm64mac/libaccesskit\.a$",
     rb"/Users/runner/\.cargo/registry/src/index\.crates\.io-[0-9a-f]+/"),
    # libwgpu_native is wgpu-native v30.0.0-rb.1's prebuilt release library (the lazy entries
    # wgpu_android_* and wgpu_macos_aarch64 of build.zig.zon: a release of the fork
    # Karakatiza666/wgpu-native, gfx-rs/wgpu-native PR #630); no build here makes it. Its Rust
    # panic locations name the crates' sources on the fork's CI runners: the registry crates and
    # the git checkout of gfx-rs/wgpu (wgpu-core 30 is a git dependency). The file must be
    # that library, unchanged (PINNED), else the scan fails.
    (r"roc-boink-(android|macos)(-.*)?\.tar\.(zst|gz)", r"(^|/)(android/wgpu/[^/]+/libwgpu_native\.so|gpu/libwgpu_native\.dylib)$",
     rb"(/home/runner|/root|/Users/runner)/\.cargo/(registry/src/index\.crates\.io-[0-9a-f]+|git/checkouts/wgpu-[0-9a-f]+/[0-9a-f]+)/"),
    # The same library in the DVUI bundle (gpu/T/, lazy entries wgpu_linux_*, wgpu_windows_* and
    # wgpu_macos_aarch64); the Windows one names its runner's drive paths.
    (r"roc-boink-dvui-platform(-.*)?\.tar\.zst", r"(^|/)gpu/(x64glibc|arm64glibc|arm64mac)/libwgpu_native\.(so|dylib)$",
     rb"(/root|/Users/runner)/\.cargo/(registry/src/index\.crates\.io-[0-9a-f]+|git/checkouts/wgpu-[0-9a-f]+/[0-9a-f]+)/"),
    (r"roc-boink-dvui-platform(-.*)?\.tar\.zst", r"(^|/)gpu/x64mingw/wgpu_native\.dll$",
     rb"C:\\Users\\runneradmin\\\.cargo\\(registry\\src\\index\.crates\.io-[0-9a-f]+|git\\checkouts\\wgpu-[0-9a-f]+\\[0-9a-f]+)\\|D:\\a\\wgpu-native\\wgpu-native\\"),
    # bin/web and bin/emit of a web spec archive (scripts/release-spec.sh) are Roc programs on
    # basic-cli 0.33.0, whose prebuilt host roc links in. Its Rust panic locations name the crates'
    # sources on basic-cli's build machine, and on macOS Rust's own CI. Each such text must also
    # be in that host (BASIC_CLI below: check_basic_cli proves it), else the scan fails.
    (r"boink-spec-web-[a-z0-9_]+-[a-z]+\.tar\.gz", r"^bin/(web|emit)$",
     rb"/Users/niclas/dev/github-runner/home/\.cargo/registry/src/index\.crates\.io-[0-9a-f]+/|/Users/runner/work/rust/rust/(build|library)/"
     rb"|/home/runner/work/_temp/[0-9a-f-]+/zig-x86_64-linux-[0-9.]+/lib/libunwind/|/home/runner/work/basic-cli/basic-cli\b"
     rb"|/home/runner/work(?![/A-Za-z0-9._-])"),
]
# The sha256 of each shipped wgpu-native library, by the end of its path in the bundle.
PINNED = {
    "android/wgpu/arm64-v8a/libwgpu_native.so": "6ecbadd80c1e58c724f544c7f58baf35e3c91f92eea4acf5690cfb1f39423b55",
    "android/wgpu/x86_64/libwgpu_native.so": "a16c6fdbf7e100dbccfcfaac28895e8c7a5c167f0913bf6e3f37022b08b6b0ff",
    "gpu/libwgpu_native.dylib": "7414649d0dae5d0db92f10dabd03e6bd71f707c20ccbb85b1ac02f879ccdad57",
    "gpu/x64glibc/libwgpu_native.so": "637587ded59a0c4dc518c9b2cd3148e314d93bb6e58979a135d4dad8944d5bb3",
    "gpu/arm64glibc/libwgpu_native.so": "8e33df0efdf6e104b9e00b8e63dec2e2083f9957ed8cba3b70d706a9769182e0",
    "gpu/x64mingw/wgpu_native.dll": "6b4577edc492c4f34aa2ad7786e57f7d12c7e337b5dbf0547fdb78d6a4802c49",
    "gpu/arm64mac/libwgpu_native.dylib": "7414649d0dae5d0db92f10dabd03e6bd71f707c20ccbb85b1ac02f879ccdad57",
}
# basic-cli 0.33.0 (the platform of tests/spec/web.roc and emit.roc): its directory in roc's
# package cache (the bundle hash, which roc checks) and, for each system of a spec archive, its
# libraries that roc links in (the host, and on Linux its libunwind) and their sha256.
BASIC_CLI = ("basic-cli 0.33.0", "Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2", {
    "x86_64-linux": [("targets/x64musl/libhost.a", "e1964ec09acc1857b8f24b42b663006b53dadcb3b135c0909e37515fc77c4e9b"),
                     ("targets/x64musl/libunwind.a", "99bb43428246200d61e7b62c99134cdb4b9712b130db14cf107d889be2200bed")],
    "aarch64-macos": [("targets/arm64mac/libhost.a", "9c17d3edfd008ba1da4614922586ce4bc6af80a5d705b630508f0a3bd092f0a9")],
})
# The pinned upstream copies: the zig-pkg directory (the dependency hash), and for each target of
# the bundle the library in it and its sha256.
ACCESSKIT = ("accesskit-c 0.23.0", "N-V-__8AAEFGZhErLHq9UH3Pw21WPLBLfjYaqLIboPjbQHTB", {
    "x64glibc": ("lib/linux/x86_64/static/libaccesskit.a",
                 "2eb98f27a33f0a7f4d7593fdbde8b967bc82b64b037feecf2056e61064cb5f32"),
    "x64mingw": ("lib/windows/x86_64/mingw/static/libaccesskit.a",
                 "a2479f82a7809677b7381bbd869a6df38b1d8c433c9c0464c5c3e550c2e45269"),
    "arm64mac": ("lib/macos/arm64/static/libaccesskit.a",
                 "ab4a59fbb2fdb19b32191a755a64c87755a742d1850f00445d7f555d6dba0451"),
})


def tmp_base(root):
    """ROOT/.tmp, made when missing (a fresh clone has none): the base of every temporary dir."""
    d = os.path.join(root, ".tmp")
    os.makedirs(d, exist_ok=True)
    return d


def check_accesskit(root, path, shipped):
    """None when SHIPPED (bytes, at PATH in the bundle) is the pinned upstream libaccesskit.a of
    its target after the packaging transform (scripts/release-normalize.py, as package-dvui.sh and
    release-dvui.sh mac-targets apply it), else why not."""
    import hashlib
    name, pkg, libs = ACCESSKIT
    target = os.path.basename(os.path.dirname(path))
    if target not in libs:
        return "no pinned upstream copy for the target %r (ACCESSKIT)" % target
    rel, sha = libs[target]
    src = os.path.join(root, "zig-pkg", pkg, rel)
    if not os.path.isfile(src):
        return "no upstream copy %s (%s) to prove it is AccessKit's: build the DVUI host first" % (src, name)
    if hashlib.sha256(open(src, "rb").read()).hexdigest() != sha:
        return "the upstream copy %s does not have the pinned sha256 of %s" % (src, name)
    work = tempfile.mkdtemp(prefix="accesskit.", dir=tmp_base(root))
    try:
        t = os.path.join(work, "libaccesskit.a")
        shutil.copy(src, t)
        os.chmod(t, 0o644)
        subprocess.run([sys.executable, "-I", os.path.join(root, "scripts", "release-normalize.py"), t],
                       check=True, stderr=subprocess.DEVNULL)
        if open(t, "rb").read() != shipped:
            return "not %s of %s after the packaging transform (release-normalize.py)" % (name, target)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return None


def check_basic_cli(asset, data):
    """None when every allowlisted text in DATA (a program of the spec archive ASSET) is also in
    a pinned library of basic-cli for the archive's system, else why not."""
    import hashlib
    name, pkg, libs = BASIC_CLI
    system = re.fullmatch(r"boink-spec-web-(.+)\.tar\.gz", asset).group(1)
    if system not in libs:
        return "no pinned host of %s for the system %r (BASIC_CLI)" % (name, system)
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    upstream = []
    for rel, sha in libs[system]:
        src = os.path.join(cache, "roc", "packages", pkg, rel)
        if not os.path.isfile(src):
            return "no upstream copy %s (%s) to prove the texts are its: build tests/spec/web.roc first" % (src, name)
        lib = open(src, "rb").read()
        if hashlib.sha256(lib).hexdigest() != sha:
            return "the upstream copy %s does not have the pinned sha256 of %s" % (src, name)
        upstream.append(lib)
    texts = {m.group(0) for a, p, t in ALLOW if re.fullmatch(a, asset) for m in re.finditer(t, data)}
    missing = sorted(t for t in texts if not any(t in lib for lib in upstream))
    if missing:
        return "the text %r is not in the host of %s" % (missing[0].decode("latin-1"), name)
    return None


def check_pinned(path, data):
    """None when DATA is the pinned wgpu-native library of PATH, else why not."""
    import hashlib
    want = next((h for p, h in PINNED.items() if path.endswith(p)), None)
    if want is None:
        return "no pinned sha256 for it (PINNED)"
    if hashlib.sha256(data).hexdigest() != want:
        return "not wgpu-native v30.0.0-rb.1's library (its sha256 differs)"
    return None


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
    def __init__(self, pats, root):
        self.pats, self.fails, self.files, self.root = pats, [], 0, root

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
        if not member and any(re.fullmatch(a, asset) and re.search(p, path) for a, p, _ in ALLOW):
            if "wgpu_native" in path:
                why = check_pinned(path, data)
            elif asset.startswith("boink-spec-web-"):
                why = check_basic_cli(asset, data)
            else:
                why = check_accesskit(self.root, path, data)
            if why:
                self.fails.append("FAIL %s / %s / -: allowlisted file not proven: %s" % (asset, path, why))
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
    scan = Scan(patterns(root, os.environ.get("HOME", "")), root)
    work = tempfile.mkdtemp(prefix="path-scan.", dir=tmp_base(root))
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
