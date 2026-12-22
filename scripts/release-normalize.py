#!/usr/bin/env python3
"""Normalize the staged copies of a release's link inputs: python3 -I scripts/release-normalize.py PATH...

Apply it to the files that go into a bundle, never to what a build links. Each PATH is a file or a
directory (every *.a, *.lib, *.o, *.obj and *.so* under it). The files are changed in place:

- An ar archive (GNU, BSD/Darwin or COFF) is packed again with rustup's llvm-ar: each member under
  its basename (two members may share one), in the archive's order, with deterministic headers
  (mtime 0, uid and gid 0, mode 644) and llvm-ar's symbol index. Each member is normalized as an
  object first. An archive of short import members only (a Windows import library) is kept byte
  for byte: it has no path, and llvm-ar would rewrite it.
- An object (a member, or a loose .o/.obj) loses its debug info with rustup's llvm-strip, in every
  format (ELF, COFF, Mach-O); a COFF object also loses .llvm_addrsig. A short import member,
  and an object that stripping does not make smaller (it has no debug info), is kept as it is.
  A Mach-O object also loses its embedded bitcode (the sections __LLVM,__bitcode and
  __LLVM,__cmdline): AccessKit's prebuilt macOS library has Rust's, from a newer LLVM than
  Xcode's, and Apple's nm then fails on the member ("Unknown attribute kind"). Nothing links it.
- A shared object (the glibc stubs: libc.so.6, ...) loses its debug info (`--strip-debug` keeps
  .dynsym, so it still links).

Needs rustup's llvm-tools (llvm-ar, llvm-strip, llvm-objcopy: `rustup component add
llvm-tools`). A member of a format none of them reads fails the run.
"""
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def llvm_bin():
    # RELEASE_LLVM_BIN: another LLVM with the same tools (the NDK's, scripts/release-android.sh).
    if os.environ.get("RELEASE_LLVM_BIN"):
        return os.environ["RELEASE_LLVM_BIN"]
    sysroot = subprocess.run(["rustc", "--print", "sysroot"], check=True, stdout=subprocess.PIPE, text=True).stdout.strip()
    base = os.path.join(sysroot, "lib", "rustlib")
    for d in sorted(os.listdir(base)):
        b = os.path.join(base, d, "bin")
        if os.path.exists(os.path.join(b, "llvm-strip")):
            return b
    sys.exit("release-normalize: no llvm-strip in %s: scripts/release-normalize.py (run by package-blitz.sh, package-dvui.sh, release-boink-tool.sh, release-plugin.sh and release-platforms.sh) needs rustup's llvm-tools (rustup component add llvm-tools)" % base)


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
    COFF object without debug info: 4.2 MB to 5.3 MB). One tool for every format: rustup's
    llvm-strip (binutils' strip is not on macOS, whose strip reads no ELF).

    COFF: .llvm_addrsig goes too. It lists symbols by index, and llvm-strip does not renumber it
    when it drops the symbols of the debug sections: lld-link then fails with "invalid symbol index
    in addrsig section" (MinGW's unwind.lib, libmingw32.lib). Without it lld keeps every section
    address-significant, which only makes identical code folding more careful."""
    if k == "import":
        return
    if k in ("elf-x86_64", "elf-aarch64", "elf-other"):
        cmd = [tool("llvm-strip"), "--strip-debug"]
    elif k == "macho":
        cmd = [tool("llvm-strip"), "--strip-debug", "--remove-section=__LLVM,__bitcode", "--remove-section=__LLVM,__cmdline"]
    elif k == "coff":
        cmd = [tool("llvm-strip"), "--strip-debug", "--remove-section=.llvm_addrsig"]
    else:
        raise SystemExit("release-normalize: %s is not an object any strip here reads (%s)" % (path, k))
    out = path + ".stripped"
    subprocess.run(cmd + ["-o", out, path], check=True)
    if os.path.getsize(out) < os.path.getsize(path):
        os.replace(out, path)
    else:
        os.remove(out)


ANON = re.compile(r"__anon_(\d+)")


def coff_rename(path, new):
    """Rename the sections and symbols of the COFF object PATH (regular or big-object) by NEW, and
    write its string table again (llvm-objcopy has no --rename-section for COFF). The string table
    must end the file, as it does in what LLVM writes."""
    d = bytearray(open(path, "rb").read())
    if d[:4] == b"\0\0\xff\xff":
        nsec, symptr, nsym = struct.unpack_from("<III", d, 44)
        sechdr, symsize = 56, 20
    else:
        nsec, symptr, nsym, opt = struct.unpack_from("<H", d, 2)[0], *struct.unpack_from("<II", d, 8), struct.unpack_from("<H", d, 16)[0]
        sechdr, symsize = 20 + opt, 18
    strtab = symptr + nsym * symsize
    old = bytes(d[strtab:strtab + struct.unpack_from("<I", d, strtab)[0]])
    if strtab + len(old) != len(d):
        raise SystemExit("release-normalize: %s: the COFF string table does not end the file" % path)
    get = lambda off: old[off:old.index(b"\0", off)].decode()
    table, offs = bytearray(), {}

    def put(name):
        b = name.encode()
        if b not in offs:
            offs[b] = 4 + len(table)
            table.extend(b + b"\0")
        return offs[b]
    refs = []  # (where, kind, name): "sec" a section header's name, "sym" a symbol's.
    for i in range(nsec):
        at = sechdr + 40 * i
        raw = bytes(d[at:at + 8]).rstrip(b"\0")
        if raw.startswith(b"/"):
            if not raw[1:].isdigit():
                raise SystemExit("release-normalize: %s: a section name %r this script does not read" % (path, raw))
            refs.append((at, "sec", get(int(raw[1:]))))
        else:
            refs.append((at, "sec", raw.decode()))
    i = 0
    while i < nsym:
        at = symptr + i * symsize
        if d[at:at + 4] == b"\0\0\0\0":
            refs.append((at, "sym", get(struct.unpack_from("<I", d, at + 4)[0])))
        else:
            refs.append((at, "sym", bytes(d[at:at + 8]).rstrip(b"\0").decode()))
        i += 1 + d[at + symsize - 1]  # its aux records
    for at, k, name in refs:
        name = new(name)
        b = name.encode()
        if len(b) <= 8:
            d[at:at + 8] = b.ljust(8, b"\0")
        elif k == "sec":
            d[at:at + 8] = ("/%d" % put(name)).encode().ljust(8, b"\0")
        else:
            d[at:at + 8] = b"\0\0\0\0" + struct.pack("<I", put(name))
    del d[strtab:]
    d += struct.pack("<I", 4 + len(table)) + table
    open(path, "wb").write(d)


def renumber_anon(path):
    """Make Zig's compiler_rt (or zigc, its libc) object deterministic in place. Its anonymous constants are named
    __anon_<N> (local symbols, and on ELF and COFF the sections .rodata..L__anon_<N> or
    .rdata$__anon_<N>), and N differs from one cold build to the next; the code is the same. Every
    __anon_<N> is renamed __anon_<I>, I its index in order of appearance (the sections, then the
    symbol table). On ELF the local symbols that no relocation uses go first (--discard-all).
    Not on COFF: it also drops locals that lld-link needs, and a Zig host's weak symbols
    (___chkstk_ms, __stack_chk_guard, ...) are then undefined at the app's link. Not on Mach-O:
    llvm-objcopy (19 and 21) drops local symbols that relocations use, and the object is then
    malformed (lld: "PC-relative ARM64_RELOC_GOT_LOAD_PAGEOFF12 relocation")."""
    run = lambda *a: subprocess.run(list(a), check=True, stdout=subprocess.PIPE, text=True).stdout
    k = kind(open(path, "rb").read(64))
    coff = k == "coff"
    if not coff and k != "macho":
        run(tool("llvm-objcopy"), "--discard-all", path)
    ids = {}
    new = lambda n: ANON.sub(lambda m: "__anon_%d" % ids.setdefault(m.group(1), len(ids)), n)
    if coff:
        coff_rename(path, new)
        return
    args = []
    for line in run(tool("llvm-objdump"), "-h", path).splitlines():
        m = re.match(r"\s*\d+\s+(\S+)\s", line)
        if m and ANON.search(m.group(1)):
            args += ["--rename-section", "%s=%s" % (m.group(1), new(m.group(1)))]
    seen = set()
    for line in run(tool("llvm-nm"), "-p", "--no-sort", path).splitlines():
        f = line.split()
        if f and ANON.search(f[-1]) and f[-1] not in seen:
            seen.add(f[-1])
            args += ["--redefine-sym", "%s=%s" % (f[-1], new(f[-1]))]
    if args:
        run(tool("llvm-objcopy"), *args, path)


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
            if name.startswith(("compiler_rt", "zigc")) and k != "import":  # Zig's runtimes
                renumber_anon(p)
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
