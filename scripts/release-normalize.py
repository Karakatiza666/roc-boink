#!/usr/bin/env python3
"""Normalize the staged copies of a release's link inputs: python3 -I scripts/release-normalize.py PATH...

Apply it to the files that go into a bundle, never to what a build links. Each PATH is a file or a
directory (every *.a, *.lib, *.o, *.obj and *.so* under it). The files are changed in place:

- An ar archive (GNU, BSD/Darwin or COFF) is packed again with rustup's llvm-ar: each member under
  its basename (two members may share one), in the archive's order, with deterministic headers
  (mtime 0, uid and gid 0, mode 644) and llvm-ar's symbol index. Each member is normalized as an
  object first. An archive of short import members only (a Windows import library) is kept byte
  for byte: it has no path, and llvm-ar would rewrite it.
- An object (a member, or a loose .o/.obj) loses its debug info, by its format: x86_64 ELF with
  binutils' strip; AArch64 ELF, COFF and Mach-O with rustup's llvm-strip. A short import member,
  and an object that stripping does not make smaller (it has no debug info), is kept as it is.
- A shared object (the glibc stubs: libc.so.6, ...) loses its debug info (`--strip-debug` keeps
  .dynsym, so it still links).

Needs binutils (strip) and rustup's llvm-tools (llvm-ar, llvm-strip: `rustup component add
llvm-tools`). A member of a format none of them reads fails the run.
"""
import os
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def llvm_bin():
    sysroot = subprocess.run(["rustc", "--print", "sysroot"], check=True, stdout=subprocess.PIPE, text=True).stdout.strip()
    base = os.path.join(sysroot, "lib", "rustlib")
    for d in sorted(os.listdir(base)):
        b = os.path.join(base, d, "bin")
        if os.path.exists(os.path.join(b, "llvm-strip")):
            return b
    sys.exit("release-normalize: no llvm-strip in %s (rustup component add llvm-tools)" % base)


LLVM = None


def tool(name):
    global LLVM
    LLVM = LLVM or llvm_bin()
    return os.path.join(LLVM, name)


def kind(body):
    """The format of an object: elf-x86_64, elf-aarch64, elf-other, coff, import, macho or other."""
    if body[:4] == b"\x7fELF":
        return {62: "elf-x86_64", 183: "elf-aarch64"}.get(struct.unpack_from("<H", body, 18)[0], "elf-other")
    if body[:4] == b"\0\0\xff\xff":
        # Version 0: a short import member; 2 or more: an anonymous (big-object) COFF.
        return "import" if struct.unpack_from("<H", body, 4)[0] == 0 else "coff"
    if body[:2] in (b"\x64\x86", b"\x64\xaa", b"\x4c\x01"):
        return "coff"
    if body[:4] in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe"):
        return "macho"
    return "other"


def ar_members(data):
    """(name, body) of every member of an ar archive, in order; the symbol tables are skipped."""
    assert data[:8] == b"!<arch>\n", "not an ar archive"
    at, longnames, out = 8, b"", []
    while at + 60 <= len(data):
        hdr = data[at:at + 60]
        assert hdr[58:60] == b"`\n", "bad ar header at %d" % at
        name = hdr[:16].rstrip(b" ")
        size = int(hdr[48:58].strip() or b"0")
        body = data[at + 60:at + 60 + size]
        at += 60 + size + (size & 1)
        if name == b"//":
            longnames = body
            continue
        if name in (b"/", b"/SYM64/"):
            continue
        if name.startswith(b"#1/"):
            k = int(name[3:])
            name, body = body[:k].rstrip(b"\0"), body[k:]
            if name.startswith(b"__.SYMDEF"):
                continue
        elif name.startswith(b"/") and name[1:].isdigit():
            off = int(name[1:])
            end = min(i for i in (longnames.find(b"\n", off), longnames.find(b"\0", off), len(longnames)) if i >= 0)
            name = longnames[off:end]
        name = os.path.basename(name.rstrip(b"/").replace(b"\\", b"/")).decode()
        out.append((name, body))
    return out


def strip_object(path, k):
    """Strip the debug info of the object PATH of kind K in place. A result that is not smaller is
    dropped: the object had no debug info, and llvm-strip can grow an object it rewrites (a Zig
    COFF object without debug info: 4.2 MB to 5.3 MB)."""
    if k == "import":
        return
    if k == "elf-x86_64":
        cmd = ["strip", "--strip-debug"]
    elif k in ("elf-aarch64", "elf-other", "coff", "macho"):
        cmd = [tool("llvm-strip"), "--strip-debug"]
    else:
        raise SystemExit("release-normalize: %s is not an object any strip here reads (%s)" % (path, k))
    out = path + ".stripped"
    subprocess.run(cmd + ["-o", out, path], check=True)
    if os.path.getsize(out) < os.path.getsize(path):
        os.replace(out, path)
    else:
        os.remove(out)


def normalize_archive(lib):
    data = open(lib, "rb").read()
    members = ar_members(data)
    kinds = [kind(b) for _, b in members]
    if kinds and all(k == "import" for k in kinds):
        return "import library, kept"
    work = tempfile.mkdtemp(prefix="normalize.", dir=os.path.join(ROOT, ".tmp"))
    try:
        files = []
        for i, ((name, body), k) in enumerate(zip(members, kinds)):
            d = os.path.join(work, "%05d" % i)  # Two members may share a basename.
            os.mkdir(d)
            p = os.path.join(d, name)
            open(p, "wb").write(body)
            strip_object(p, k)
            files.append(p)
        fmt = "darwin" if "macho" in kinds else "coff" if any(k in ("coff", "import") for k in kinds) else "gnu"
        rsp = os.path.join(work, "members.rsp")
        open(rsp, "w").write("\n".join(files) + "\n")
        out = os.path.join(work, "out.a")
        subprocess.run([tool("llvm-ar"), "qcsD", "--format=" + fmt, out, "@" + rsp], check=True)
        mode = os.stat(lib).st_mode
        shutil.move(out, lib)
        os.chmod(lib, mode)
        return "%d members, %s" % (len(members), fmt)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def normalize(path):
    head = open(path, "rb").read(64)
    if head[:8] == b"!<arch>\n":
        return normalize_archive(path)
    k = kind(head)
    if k == "other":
        return None
    os.chmod(path, os.stat(path).st_mode | 0o200)
    strip_object(path, k)
    return k


def wanted(name):
    return name.endswith((".a", ".lib", ".o", ".obj")) or ".so" in name


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    os.makedirs(os.path.join(ROOT, ".tmp"), exist_ok=True)
    for arg in sys.argv[1:]:
        paths = [arg] if os.path.isfile(arg) else sorted(
            os.path.join(d, f) for d, _, fs in os.walk(arg) for f in fs if wanted(f))
        for p in paths:
            if os.path.islink(p):
                continue
            before = os.path.getsize(p)
            what = normalize(p)
            if what is not None:
                print("[release-normalize] %s: %s, %d -> %d B" % (p, what, before, os.path.getsize(p)), file=sys.stderr)


if __name__ == "__main__":
    main()
