#!/usr/bin/env python3
"""RB1: is the macOS platform bundle reproducible? (the section `macrepro` of the Mac job of macos.yml)

  scripts/macos-repro.py compare ROOT_A ROOT_B VERSION
  scripts/macos-repro.py --self-test

ROOT_A and ROOT_B are two build roots (in the job: build A saved, and build B at the path where A was built), each after `scripts/macos.sh host` and
`scripts/release-macos.sh bundle VERSION` (each with its own cold Zig cache). Then:
  1. libhost.a as built (platforms/macos/targets/arm64mac/, what links; never shipped, so a report
     only): the sha256 of each archive member (parsed here, BSD `#1/N` names and repeated names
     kept apart), and for each member that differs, whether its printable strings differ only in
     `__anon_N` numbers, /Users/runner/... or /var/folders/... paths (masked), or in more;
  2. the bundles of dist/macos-VERSION (roc-boink-*.tar.zst): names and sha256, and in a bundle
     that differs the sha256 of each file; an archive in it (the staged libhost.a, normalized by
     scripts/release-normalize.py in release-macos.sh) gets the member compare of 1 with evidence:
     the first 20 differing byte offsets of each member, the section and symbol of
     each run of them, and on Darwin `otool -l` of both, diffed;
  3. a path scan of each root's bundles: scripts/release-path-scan.py DIST ROOT (when it exists),
     and here PATTERNS in each bundle file and archive member (/var/folders, DerivedData and the
     Xcode paths, which release-path-scan.py does not name).
Exit 1 on any difference of the bundles or a path hit, with the evidence printed; 0 when the
bundles are equal and clean.

--self-test (Linux): fixtures of two roots; equal ones pass, and the mutants (a changed member, with its offsets,
a member that differs only in __anon_N, a planted path in libhost.a, a planted path in the
bundle, a different bundle) fail with their message. Needs the zstd CLI.
"""
import collections
import hashlib
import importlib.util
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

LIB = "platforms/macos/targets/arm64mac/libhost.a"
PATTERNS = [b"/Users/runner", b"/var/folders", b".zig-cache/o/", b"DerivedData", b"/Applications/Xcode", b"Xcode.app"]
MASKS = [(re.compile(rb"__anon_\d+"), b"__anon_N"), (re.compile(rb"/Users/runner[^\x00\s]*"), b"<USERS_RUNNER>"),
         (re.compile(rb"/var/folders[^\x00\s]*"), b"<VAR_FOLDERS>")]
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def members(path):
    """[(name, bytes)] of an ar archive (GNU or BSD names)."""
    data = open(path, "rb").read()
    if not data.startswith(b"!<arch>\n"):
        raise SystemExit("macos-repro: %s is not an ar archive" % path)
    i, out, gnu_names = 8, [], b""
    while i + 60 <= len(data):
        h = data[i:i + 60]
        name, size = h[:16].rstrip(), int(h[48:58])
        body = data[i + 60:i + 60 + size]
        i += 60 + size + (size & 1)
        if name.startswith(b"#1/"):
            n = int(name[3:])
            name, body = body[:n].rstrip(b"\0"), body[n:]
        elif name == b"//":
            gnu_names = body
            continue
        elif name.startswith(b"/") and name[1:].isdigit() and gnu_names:
            o = int(name[1:])
            name = gnu_names[o:gnu_names.index(b"/\n", o)]
        else:
            name = name.rstrip(b"/")
        out.append((name.decode("utf-8", "replace"), body))
    return out


def keyed(path):
    """{name or name#k (the k-th repeat): bytes}; the symbol tables are left out."""
    seen, out = collections.Counter(), {}
    for name, body in members(path):
        if name in ("", "__.SYMDEF", "__.SYMDEF SORTED", "/", "/SYM64"):
            continue
        seen[name] += 1
        out[name if seen[name] == 1 else "%s#%d" % (name, seen[name])] = body
    return out


def strings(b):
    return re.findall(rb"[\x20-\x7e]{4,}", b)


def masked(b):
    for rx, to in MASKS:
        b = rx.sub(to, b)
    return b


def why_differs(a, b):
    sa, sb = strings(a), strings(b)
    ma, mb = collections.Counter(map(masked, sa)), collections.Counter(map(masked, sb))
    kinds = sorted({k for s in set(sa) ^ set(sb) for k, rx in (("__anon_N", MASKS[0][0]), ("/Users/runner", MASKS[1][0]), ("/var/folders", MASKS[2][0])) if rx.search(s)})
    if len(a) != len(b):
        size = "sizes %d vs %d" % (len(a), len(b))
    else:
        size = "same size, %d bytes differ" % sum(x != y for x, y in zip(a, b))
    if ma == mb:
        return "%s; strings differ only in %s" % (size, ", ".join(kinds) or "nothing (non-string bytes only)")
    extra = sorted((ma - mb).keys())[:5], sorted((mb - ma).keys())[:5]
    return "%s; strings differ beyond __anon_N and the runner paths (%s): A-only %s, B-only %s" % (size, ", ".join(kinds) or "none of them", extra[0], extra[1])


def sha(b):
    return hashlib.sha256(b).hexdigest()


def where(b, off):
    """Where the file offset `off` of a 64-bit little-endian Mach-O object lies:
    "SEGMENT,section+0xN (after SYMBOL)", the symbol being the last one at or before it in that
    section; "" for another file or an offset in no section."""
    if b[:4] != b"\xcf\xfa\xed\xfe":
        return ""
    try:
        sections, symtab, o = [], None, 32
        for _ in range(struct.unpack_from("<I", b, 16)[0]):
            cmd, size = struct.unpack_from("<II", b, o)
            if cmd == 0x19:  # LC_SEGMENT_64
                for p in range(o + 72, o + 72 + 80 * struct.unpack_from("<I", b, o + 64)[0], 80):
                    sect, seg = (b[q:q + 16].rstrip(b"\0").decode() for q in (p, p + 16))
                    addr, length, start, _, _, _, flags = struct.unpack_from("<QQIIIII", b, p + 32)
                    # S_ZEROFILL (1) has no bytes in the file.
                    sections.append((seg, sect, addr, 0 if flags & 0xff == 1 else length, start))
            elif cmd == 0x2:  # LC_SYMTAB
                symtab = struct.unpack_from("<IIII", b, o + 8)
            o += size
        for number, (seg, sect, addr, length, start) in enumerate(sections, 1):
            if not start <= off < start + length:
                continue
            at, best = addr + off - start, None
            if symtab:
                symoff, nsyms, stroff, _ = symtab
                for i in range(nsyms):
                    strx, kind, sec, _, value = struct.unpack_from("<IBBHQ", b, symoff + 16 * i)
                    # Not a debug entry (N_STAB), defined in this section (N_SECT).
                    if not kind & 0xe0 and kind & 0x0e == 0x0e and sec == number and value <= at and (not best or value > best[0]) and not b.startswith(b"ltmp", stroff + strx):
                        best = value, b[stroff + strx:b.index(b"\0", stroff + strx)].decode("utf-8", "replace")
            return "%s,%s+0x%x%s" % (seg, sect, off - start, " (after %s)" % best[1] if best else "")
    except (struct.error, ValueError):
        pass
    return ""


def evidence(name, a, b):
    """The first 20 differing byte offsets, and the section and symbol of each run of them; on Darwin `otool -l` of both, diffed (LC_UUID or a section?)."""
    offs = [i for i in range(min(len(a), len(b))) if a[i] != b[i]][:20]
    print("    first differing offsets of %s: %s" % (name, " ".join("0x%x" % o for o in offs) or "none (only the length)"))
    for o in (o for i, o in enumerate(offs) if not i or o != offs[i - 1] + 1):
        if where(a, o):
            print("    0x%x is in %s" % (o, where(a, o)))
    if sys.platform != "darwin":
        return
    import difflib
    w = tempfile.mkdtemp(prefix="macrepro-otool-", dir=os.environ.get("TMPDIR") or None)
    try:
        outs = []
        for side, body in (("a", a), ("b", b)):
            f = os.path.join(w, side + ".o")
            open(f, "wb").write(body)
            r = subprocess.run(["otool", "-l", f], capture_output=True, text=True)
            outs.append((r.stdout + r.stderr).replace(f, "X.o").splitlines())
        d = list(difflib.unified_diff(outs[0], outs[1], "A/" + name, "B/" + name, lineterm="", n=6))
        print("    otool -l diff of %s:%s" % (name, "" if d else " none (the load commands are equal)"))
        for line in d[:200]:
            print("      " + line)
    finally:
        shutil.rmtree(w, ignore_errors=True)


def compare_lib(la, lb, show=False):
    bad = 0
    ma, mb = keyed(la), keyed(lb)
    print("libhost.a: A %d B, %d members; B %d B, %d members" % (os.path.getsize(la), len(ma), os.path.getsize(lb), len(mb)))
    for n in sorted(set(ma) | set(mb)):
        if n not in ma or n not in mb:
            bad += 1
            print("  member %s: only in %s" % (n, "A" if n in ma else "B"))
        elif ma[n] != mb[n]:
            bad += 1
            print("  member %s DIFFERS: %s  %s/%s" % (n, why_differs(ma[n], mb[n]), sha(ma[n])[:12], sha(mb[n])[:12]))
            if show:
                evidence(n, ma[n], mb[n])
    print("libhost.a: %d of %d members differ" % (bad, len(set(ma) | set(mb))))
    return bad


def unpack(tarball, into):
    os.makedirs(into)
    # bsdtar (macOS) reads zstd itself; GNU tar needs the zstd CLI.
    cmd = ["tar", "--zstd", "-xf", tarball, "-C", into] if shutil.which("zstd") and sys.platform != "darwin" else ["tar", "-xf", tarball, "-C", into]
    subprocess.run(cmd, check=True)


def files(top):
    out = {}
    for d, _, fs in os.walk(top):
        for f in fs:
            p = os.path.join(d, f)
            out[os.path.relpath(p, top)] = open(p, "rb").read()
    return out


def bundles(root, version):
    d = os.path.join(root, "dist", "macos-" + version)
    return {re.sub(r"-[^-]+\.tar\.zst$", "", f): os.path.join(d, f) for f in sorted(os.listdir(d)) if f.endswith(".tar.zst")} if os.path.isdir(d) else {}


def compare_bundles(ba, bb, work):
    bad = 0
    for k in sorted(set(ba) | set(bb)):
        if k not in ba or k not in bb:
            bad += 1
            print("bundle %s: only in %s" % (k, "A" if k in ba else "B"))
            continue
        ha, hb = sha(open(ba[k], "rb").read()), sha(open(bb[k], "rb").read())
        same = ha == hb
        print("bundle %s: A %s %s, B %s %s: %s" % (k, os.path.basename(ba[k]), ha[:16], os.path.basename(bb[k]), hb[:16], "equal" if same else "DIFFER"))
        if same:
            continue
        bad += 1
        ua, ub = os.path.join(work, "a-" + k), os.path.join(work, "b-" + k)
        unpack(ba[k], ua)
        unpack(bb[k], ub)
        fa, fb = files(ua), files(ub)
        for f in sorted(set(fa) | set(fb)):
            if fa.get(f) != fb.get(f):
                print("  file %s: %s" % (f, "only in one" if f not in fa or f not in fb else "%d vs %d B, %s" % (len(fa[f]), len(fb[f]), why_differs(fa[f], fb[f]))))
                if f in fa and f in fb and fa[f].startswith(b"!<arch>\n") and fb[f].startswith(b"!<arch>\n"):
                    print("  %s, as shipped:" % f)
                    compare_lib(os.path.join(ua, f), os.path.join(ub, f), show=True)
    return bad


def scan_bytes(label, b):
    hits = 0
    for p in PATTERNS:
        if p in b:
            hits += 1
            i = b.index(p)
            ctx = b[max(0, i - 40):i + 80].replace(b"\0", b" ")
            print("  path hit: %s: %s (%d times), e.g. %r" % (label, p.decode(), b.count(p), ctx))
    return hits


def is_upstream(path, data):
    """wgpu-native's prebuilt library, unchanged (release-path-scan.py PINNED): its paths are
    those of its own build runner."""
    spec = importlib.util.spec_from_file_location("path_scan", os.path.join(ROOT, "scripts", "release-path-scan.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return any(path.endswith(p) and hashlib.sha256(data).hexdigest() == h for p, h in mod.PINNED.items())


def path_scan(root, bundle_paths, work):
    """The path hits in the bundles of one root: scripts/release-path-scan.py DIST ROOT, then PATTERNS here."""
    hits = 0
    ext = os.path.join(ROOT, "scripts", "release-path-scan.py")
    if os.path.exists(ext) and bundle_paths:
        d = os.path.dirname(next(iter(bundle_paths.values())))
        print("path scan: scripts/release-path-scan.py %s %s" % (d, root))
        sys.stdout.flush()
        if subprocess.run([sys.executable, "-I", ext, d, root]).returncode != 0:
            hits += 1
    os.makedirs(work, exist_ok=True)
    for k, p in sorted(bundle_paths.items()):
        u = os.path.join(work, "scan-" + k)
        unpack(p, u)
        for f, b in sorted(files(u).items()):
            label = "%s/%s" % (os.path.basename(p), f)
            if b.startswith(b"!<arch>\n"):
                fp = os.path.join(u, f)
                for n, mb in sorted(keyed(fp).items()):
                    hits += scan_bytes("%s(%s)" % (label, n), mb)
            elif not is_upstream(f, b):
                hits += scan_bytes(label, b)
    print("path scan: %d hits" % hits)
    return hits


def compare(ra, rb, version):
    work = tempfile.mkdtemp(prefix="macrepro-", dir=os.environ.get("TMPDIR") or None)
    try:
        print("== 1. libhost.a as built (what links, not shipped: a report, not counted)")
        compare_lib(os.path.join(ra, LIB), os.path.join(rb, LIB))
        bad = 0
        print("== 2. bundles")
        ba, bb = bundles(ra, version), bundles(rb, version)
        if not ba or not bb:
            print("no bundles in %s or %s" % (ra, rb))
            bad += 1
        bad += compare_bundles(ba, bb, work)
        hits = 0
        for side, r, bs in (("A", ra, ba), ("B", rb, bb)):
            print("== 3. path scan (%s)" % side)
            hits += path_scan(r, bs, os.path.join(work, side))
        print("macos-repro: %d differences, %d path hits: %s" % (bad, hits, "FAIL" if bad or hits else "ok (reproducible and clean)"))
        return 1 if bad or hits else 0
    finally:
        shutil.rmtree(work, ignore_errors=True)


# --- self-test ---

def write_ar(path, mem):
    """A BSD-style archive (every name as #1/N, as Apple's libtool writes them)."""
    with open(path, "wb") as f:
        f.write(b"!<arch>\n")
        for name, body in mem:
            n = name.encode()
            pad = n + b"\0" * (-len(n) % 8)
            data = pad + body
            f.write(("%-16s%-12d%-6d%-6d%-8s%-10d`\n" % ("#1/%d" % len(pad), 0, 0, 0, "644", len(data))).encode())
            f.write(data + (b"\n" if len(data) & 1 else b""))


def make_root(top, version, mem, bundle_extra=b""):
    os.makedirs(os.path.join(top, os.path.dirname(LIB)))
    write_ar(os.path.join(top, LIB), mem)
    st = os.path.join(top, "stage")
    os.makedirs(os.path.join(st, "targets/arm64mac"))
    open(os.path.join(st, "main.roc"), "wb").write(b"platform main\n" + bundle_extra)
    shutil.copy(os.path.join(top, LIB), os.path.join(st, "targets/arm64mac/libhost.a"))
    d = os.path.join(top, "dist", "macos-" + version)
    os.makedirs(d)
    t = os.path.join(d, "roc-boink-macos-H.tar")
    # Fixed mtimes and owners, so that equal inputs make equal tarballs.
    subprocess.run(["tar", "--sort=name", "--mtime=@0", "--owner=0", "--group=0", "--numeric-owner", "-cf", t, "-C", st, "."], check=True)
    subprocess.run(["zstd", "-q", "--rm", t, "-o", t + ".zst"], check=True)


def macho(body):
    """A Mach-O object with one section __LLVM,__swift_modhash holding `body`, and the symbol
    _hash at its start."""
    start = 32 + 152 + 24
    sym, names = start + len(body), b"\0_hash\0"
    head = struct.pack("<8I", 0xfeedfacf, 0x100000c, 0, 1, 2, 176, 0, 0)
    seg = struct.pack("<II16sQQQQIIII", 0x19, 152, b"", 0, len(body), start, len(body), 7, 7, 1, 0)
    sect = struct.pack("<16s16sQQIIIIIIII", b"__swift_modhash", b"__LLVM", 0, len(body), start, 0, 0, 0, 0, 0, 0, 0)
    symtab = struct.pack("<6I", 2, 24, sym, 1, sym + 16, len(names))
    return head + seg + sect + symtab + body + struct.pack("<IBBHQ", 1, 0x0e, 1, 0, 0) + names


def self_test():
    if not shutil.which("zstd"):
        print("macos-repro: self-test: no zstd CLI: FAIL")
        return 1
    base = [("boink_engine_zcu.o", b"\xcf\xfa\xed\xfe code __anon_123 data"), ("host.o", b"\xcf\xfa\xed\xfe swift host"),
            ("host.o", b"\xcf\xfa\xed\xfe second host.o")]
    cases = [
        ("equal", base, b"", 0, "ok (reproducible and clean)"),
        ("changed member", [base[0], ("host.o", b"\xcf\xfa\xed\xfe swift HOST"), base[2]], b"", 1, "first differing offsets of host.o: 0xb 0xc 0xd 0xe"),
        ("repeated name", base[:2] + [("host.o", b"\xcf\xfa\xed\xfe second host.X")], b"", 1, "member host.o#2 DIFFERS"),
        ("anon only", [("boink_engine_zcu.o", b"\xcf\xfa\xed\xfe code __anon_987 data")] + base[1:], b"", 1, "strings differ only in __anon_N"),
        ("path in lib", base[:1] + [("host.o", b"\xcf\xfa\xed\xfe /Users/runner/work/x/host.swift")] + base[2:], b"", 1, "roc-boink-macos-H.tar.zst/targets/arm64mac/libhost.a(host.o): /Users/runner"),
        ("path in bundle", base, b"-- /var/folders/ab/T/x\n", 1, "path hit: roc-boink-macos-H.tar.zst/main.roc: /var/folders"),
        ("xcode path", base, b"/Applications/Xcode_16.4.app\n", 1, "file main.roc"),
    ]
    cases = [(name, base, *rest) for name, *rest in cases]
    cases.append(("named section", base + [("Panes.o", macho(b"A" * 16))], base + [("Panes.o", macho(b"AAAA" + b"B" * 12))], b"", 1, "is in __LLVM,__swift_modhash+0x4 (after _hash)"))
    fails = 0
    for name, mem_a, mem_b, extra, want, msg in cases:
        w = tempfile.mkdtemp(prefix="macrepro-st-", dir=os.environ.get("TMPDIR") or None)
        try:
            make_root(os.path.join(w, "a"), "9.9.9", mem_a)
            make_root(os.path.join(w, "bb", "b"), "9.9.9", mem_b, extra)
            out = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), "compare", os.path.join(w, "a"), os.path.join(w, "bb", "b"), "9.9.9"],
                                 capture_output=True, text=True, timeout=60)
            ok = out.returncode == want and msg in out.stdout
            print("macos-repro: self-test: %s: exit %d%s" % (name, out.returncode, " ok" if ok else ": FAIL (wanted %d and %r)" % (want, msg)))
            if not ok:
                print(out.stdout + out.stderr)
                fails += 1
        finally:
            shutil.rmtree(w, ignore_errors=True)
    print("macos-repro: self-test: %s" % ("FAIL (%d)" % fails if fails else "ok"))
    return 1 if fails else 0


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    if len(argv) == 4 and argv[0] == "compare":
        return compare(*argv[1:])
    sys.exit(__doc__)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
