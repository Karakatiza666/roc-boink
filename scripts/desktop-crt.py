#!/usr/bin/env python3
"""The compiler-rt check of the desktop platform (docs/gpu/blitz-design.md 2.7, milestone M0).

A desktop app links three producers of runtime routines: the Roc app (its object and the Roc
builtins object that `roc build` adds, both from the Roc compiler), the Zig engine
(`libshp_engine.a`, Zig's compiler-rt with `-fcompiler-rt`) and Rust (std and
`compiler_builtins`, in `libhost.a`, which also bundles the Zig archive). A symbol defined
strong (nm type T, D, B or R) by two of them is a duplicate definition (a link error, or one
silently winning when it comes from an archive member). This lists, per producer, the strong
and weak definitions of compiler-rt routines and fails when any global symbol is strong in
more than one producer.

The Roc builtins object is not kept by `roc build`; it is embedded in the `roc` binary, so it
is carved out of it (every x86-64 relocatable ELF object that defines `roc_builtins_str_split`).

    desktop-crt.py --roc ROC --host libhost.a --engine libshp_engine.a [--app APP.a ...] [--bin EXE ...]
"""
import argparse, os, re, struct, subprocess, sys, tempfile

CRT = re.compile(r'^__(u?(div|mod)[sdt]i3|u?divmod[sdt]i4|mul[osv]?[sdt]i[34]|mul[sdt]f3|ashl|ashr|lshr|float|fix|trunc|extend|pow|cmp|neg|clz|ctz|ffs|popcount|bswap|parity|abs|add[sdtvh]|sub[sdtvh]|div[sdth]f3|udivei4|umodei4|divei4|modei4|zig_probe_stack|eq[sdth]f2|ne[sdth]f2|lt[sdth]f2|le[sdth]f2|gt[sdth]f2|ge[sdth]f2|un[sdth]f2)')
STRONG = set('TDBR')
WEAK = set('WV')


def nm(path):
    """(member, type, name) of every defined global symbol."""
    out = subprocess.run(['nm', '-A', '--defined-only', '-g', path], capture_output=True, text=True).stdout
    rows = []
    for line in out.splitlines():
        parts = line.split()
        if len(parts) != 3:
            continue
        # "archive:member:address" (or "object:address"), the type, the name.
        where = parts[0].rsplit(':', 1)[0]
        rows.append((where, parts[1], parts[2]))
    return rows


def carve_builtins(roc, out_dir):
    data = open(roc, 'rb').read()
    objs = []
    i = 0
    while True:
        i = data.find(b'\x7fELF\x02\x01\x01', i + 1)
        if i < 0:
            break
        e_type, e_machine = struct.unpack_from('<HH', data, i + 16)
        if e_type != 1 or e_machine != 62:
            continue
        e_shoff = struct.unpack_from('<Q', data, i + 0x28)[0]
        e_shentsize, e_shnum = struct.unpack_from('<HH', data, i + 0x3A)
        size = e_shoff + e_shentsize * e_shnum
        if size <= 64 or i + size > len(data):
            continue
        p = os.path.join(out_dir, f'roc-embedded-{len(objs)}.o')
        with open(p, 'wb') as f:
            f.write(data[i:i + size])
        if any(n == 'roc_builtins_str_split' and t == 'T' for _, t, n in nm(p)):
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
    a = ap.parse_args()

    zig_rows = nm(a.engine)
    zig_members = {m.split(':', 1)[1] if ':' in m else m for m, _, _ in zig_rows}
    host_rows = nm(a.host)
    # libhost.a bundles the Zig archive's members: those are Zig's, the rest Rust's.
    rust_rows = [r for r in host_rows if r[0].split(':', 1)[-1] not in zig_members]
    with tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR')) as tmp:
        builtins = carve_builtins(a.roc, tmp)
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
            rows = subprocess.run(['nm', exe], capture_output=True, text=True).stdout.split('\n')
            crt = [l.split() for l in rows if len(l.split()) == 3 and CRT.match(l.split()[2])]
            kinds = {}
            for _, t, _ in crt:
                kinds[t] = kinds.get(t, 0) + 1
            print(f'crt: {os.path.basename(exe)}: linked; compiler-rt routines in the binary by nm type: {dict(sorted(kinds.items()))}')
        if fails == 0:
            print('crt: pass: no global symbol is strong in two of the Roc app/builtins, the Zig engine and Rust')
        return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
