#!/usr/bin/env python3
"""The compiler-rt check of the desktop platform (docs/gpu/blitz-design.md 2.7, milestone M0).

A desktop app links three producers of runtime routines: the Roc app (its object and the Roc
builtins object that `roc build` adds, both from the Roc compiler), the Zig engine
(`libboink_engine.a`, Zig's compiler-rt with `-fcompiler-rt`) and Rust (std and
`compiler_builtins`, in `libhost.a`, which also bundles the Zig archive). A symbol defined
strong (nm type T, D, B or R) by two of them is a duplicate definition (a link error, or one
silently winning when it comes from an archive member). This lists, per producer, the strong
and weak definitions of compiler-rt routines and fails when any global symbol is strong in
more than one producer.

The Roc builtins object is not kept by `roc build`; it is embedded in the `roc` binary, so it
is carved out of it (every relocatable object of the target's format and architecture that
defines `roc_builtins_str_split`).

Milestone M7: `--format` names the target's object format (elf-x86_64, the default;
elf-aarch64, coff-x86_64, macho-x86_64, macho-arm64) and `--nm` an nm that reads it (LLVM's
llvm-nm for COFF and Mach-O, from rustup's llvm-tools). Mach-O names carry one more leading
underscore, which is dropped before matching.

    desktop-crt.py --roc ROC --host libhost.a --engine libboink_engine.a [--format F] [--nm NM]
                   [--app APP.a ...] [--bin EXE ...]
"""
import argparse, os, re, struct, subprocess, sys, tempfile

CRT = re.compile(r'^__(u?(div|mod)[sdt]i3|u?divmod[sdt]i4|mul[osv]?[sdt]i[34]|mul[sdt]f3|ashl|ashr|lshr|float|fix|trunc|extend|pow|cmp|neg|clz|ctz|ffs|popcount|bswap|parity|abs|add[sdtvh]|sub[sdtvh]|div[sdth]f3|udivei4|umodei4|divei4|modei4|zig_probe_stack|eq[sdth]f2|ne[sdth]f2|lt[sdth]f2|le[sdth]f2|gt[sdth]f2|ge[sdth]f2|un[sdth]f2)')
STRONG = set('TDBR')
WEAK = set('WV')


NM = 'nm'
MACHO = False


def nm(path):
    """(member, type, name) of every defined global symbol."""
    out = subprocess.run([NM, '-A', '--defined-only', '-g', path], capture_output=True, text=True).stdout
    rows = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) == 3:
            # GNU nm: "archive:member:address" (or "object:address"), the type, the name.
            where = parts[0].rsplit(':', 1)[0]
        elif len(parts) == 4:
            # llvm-nm: "archive:member:" "address" type name.
            where = parts[0].rstrip(':')
            parts = parts[1:]
        else:
            continue
        name = parts[2]
        if MACHO and name.startswith('_'):
            name = name[1:]
        rows.append((where, parts[1], name))
    return rows


def macho_size(data, i):
    """The length of the 64-bit Mach-O object at `i` (the end of its furthest data)."""
    ncmds, sizeofcmds = struct.unpack_from('<II', data, i + 16)
    end = 32 + sizeofcmds
    off = i + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from('<II', data, off)
        if size < 8 or off + size > len(data):
            return 0
        if cmd == 0x19:  # LC_SEGMENT_64
            fileoff, filesize = struct.unpack_from('<QQ', data, off + 40)
            end = max(end, fileoff + filesize)
            nsects = struct.unpack_from('<I', data, off + 64)[0]
            for k in range(nsects):
                sec = off + 72 + k * 80
                reloff, nreloc = struct.unpack_from('<II', data, sec + 56)
                end = max(end, reloff + nreloc * 8)
        elif cmd == 0x2:  # LC_SYMTAB
            symoff, nsyms, stroff, strsize = struct.unpack_from('<IIII', data, off + 8)
            end = max(end, symoff + nsyms * 16, stroff + strsize)
        off += size
    return end


def coff_size(data, i):
    """The length of the COFF object at `i`, or 0 when the header is not plausible."""
    nsec, _, symptr, nsyms, opt, _ = struct.unpack_from('<HIIIHH', data, i + 2)
    if opt != 0 or not (0 < nsec < 2000) or symptr < 20 or nsyms == 0 or i + symptr + nsyms * 18 + 4 > len(data):
        return 0
    if data[i + 20:i + 21] != b'.':
        return 0
    strsize = struct.unpack_from('<I', data, i + symptr + nsyms * 18)[0]
    end = symptr + nsyms * 18 + strsize
    return end if end < (256 << 20) else 0


FORMATS = {
    'elf-x86_64': ('elf', 62),
    'elf-aarch64': ('elf', 183),
    'coff-x86_64': ('coff', 0x8664),
    'macho-x86_64': ('macho', 0x01000007),
    'macho-arm64': ('macho', 0x0100000C),
}


def carve_builtins(roc, out_dir, fmt='elf-x86_64'):
    kind, machine = FORMATS[fmt]
    data = open(roc, 'rb').read()
    objs = []
    magic = b'\x7fELF\x02\x01\x01' if kind == 'elf' else b'\xcf\xfa\xed\xfe' if kind == 'macho' else struct.pack('<H', machine)
    i = 0
    n = 0
    while True:
        i = data.find(magic, i + 1)
        if i < 0:
            break
        size = 0
        if kind == 'elf':
            e_type, e_machine = struct.unpack_from('<HH', data, i + 16)
            if e_type != 1 or e_machine != machine:
                continue
            e_shoff = struct.unpack_from('<Q', data, i + 0x28)[0]
            e_shentsize, e_shnum = struct.unpack_from('<HH', data, i + 0x3A)
            size = e_shoff + e_shentsize * e_shnum
        elif kind == 'macho':
            cpu, _, ftype = struct.unpack_from('<iIi', data, i + 4)
            if ftype != 1 or (cpu & 0xffffffff) != machine:
                continue
            size = macho_size(data, i)
        else:
            if i + 20 > len(data):
                continue
            size = coff_size(data, i)
            if size and b'roc_builtins_str_split' not in data[i:i + size]:
                continue
        if size <= 64 or i + size > len(data):
            continue
        p = os.path.join(out_dir, f'roc-embedded-{n}.o')
        n += 1
        with open(p, 'wb') as f:
            f.write(data[i:i + size])
        if any(nm_name == 'roc_builtins_str_split' and t == 'T' for _, t, nm_name in nm(p)):
            objs.append(p)
        else:
            os.remove(p)
    return objs


def summary(rows):
    crt = [(t, n) for _, t, n in rows if CRT.match(n)]
    s = sum(1 for t, _ in crt if t in STRONG)
    w = sum(1 for t, _ in crt if t in WEAK)
    return s, w


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--roc', required=True)
    ap.add_argument('--host', required=True)
    ap.add_argument('--engine', required=True)
    ap.add_argument('--app', action='append', default=[])
    ap.add_argument('--bin', action='append', default=[])
    ap.add_argument('--format', default='elf-x86_64', choices=sorted(FORMATS))
    ap.add_argument('--nm', default='nm')
    a = ap.parse_args()
    global NM, MACHO
    NM = a.nm
    MACHO = a.format.startswith('macho')

    zig_rows = nm(a.engine)
    zig_members = {m.split(':', 1)[1] if ':' in m else m for m, _, _ in zig_rows}
    host_rows = nm(a.host)
    # libhost.a bundles the Zig archive's members: those are Zig's, the rest Rust's.
    rust_rows = [r for r in host_rows if r[0].split(':', 1)[-1] not in zig_members]
    with tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR')) as tmp:
        builtins = carve_builtins(a.roc, tmp, a.format)
        if not builtins:
            print('crt: FAIL no Roc builtins object found in', a.roc)
            return 1
        producers = {'roc-builtins': [], 'zig': zig_rows, 'rust': rust_rows}
        # The builtins objects of the embedded targets; all must agree with the host.
        for b in builtins:
            producers['roc-builtins'] += nm(b)
        for app in a.app:
            producers['roc-app ' + os.path.basename(app)] = nm(app)
        fails = 0
        strong = {}
        for name, rows in producers.items():
            s, w = summary(rows)
            extra = f' ({len(builtins)} embedded objects)' if name == 'roc-builtins' else ''
            print(f'crt: {name:<24} compiler-rt routines: {s:4} strong, {w:4} weak{extra}')
            strong[name] = {n for _, t, n in rows if t in STRONG}
        names = list(producers)
        for i, x in enumerate(names):
            for y in names[i + 1:]:
                if x.startswith('roc-') and y.startswith('roc-'):
                    continue  # the app and the builtins come from one compiler, linked once
                dup = sorted(strong[x] & strong[y])
                if dup:
                    fails += 1
                    print(f'crt: FAIL strong in both {x} and {y}: {" ".join(dup[:20])}{" ..." if len(dup) > 20 else ""}')
        for exe in a.bin:
            rows = subprocess.run([NM, exe], capture_output=True, text=True).stdout.split('\n')
            crt = [l.split() for l in rows if len(l.split()) == 3 and CRT.match(l.split()[2])]
            kinds = {}
            for _, t, _ in crt:
                kinds[t] = kinds.get(t, 0) + 1
            print(f'crt: {os.path.basename(exe)}: linked; compiler-rt routines in the binary by nm type: {dict(sorted(kinds.items()))}')
        if fails == 0:
            print(f'crt: pass ({a.format}): no global symbol is strong in two of the Roc app/builtins, the Zig engine and Rust')
        return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
