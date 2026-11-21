#!/usr/bin/env python3
"""Where a macOS libhost.a's external symbols come from (milestone M7, scripts/desktop.sh cross).

Without Apple's SDK the final Mach-O link of an app stops at the symbols of libobjc and the
frameworks; this checks that those are the only ones left. Every undefined global symbol of
the archive that no member defines (Roc's `roc_*` aside) is classed as libSystem (an export
of the libSystem stub `roc` links with, read from the `.tbd` text embedded in the roc
binary), libobjc or a framework (by prefix), or other. Exit 1 when any is "other".

    macsyms.py LLVM_NM ROC libhost.a
"""
import re, subprocess, sys

FRAMEWORK = re.compile(
    r'^_(objc_|object_|class_|sel_|protocol_|ivar_|method_|OBJC_|_objc|'  # libobjc
    r'CF|kCF|_CF|_kCF|CG|kCG|CT|kCT|CV|kCV|MTL|NS|_NS|kAX|AX|CA|kCA|'  # CoreFoundation, CoreGraphics, CoreText, CoreVideo, Metal, AppKit/Foundation, QuartzCore
    r'Sec|kSec|SSL|CMS|Authorization|LS|kLS|TIS|kTIS|UC|Get|LMGet)'  # Security, Carbon/ApplicationServices
)


def libsystem(roc):
    d = open(roc, 'rb').read()
    syms = set()
    starts = [m.start() for m in re.finditer(rb'--- !tapi-tbd', d)]
    for i, st in enumerate(starts):
        end = starts[i + 1] if i + 1 < len(starts) else st + 3_000_000
        e2 = d.find(b'\n...', st, end)
        blk = d[st:e2 if e2 > 0 else end]
        m = re.search(rb"install-name:\s*'([^']*)'", blk)
        inst = m.group(1).decode() if m else ''
        if not (inst.startswith('/usr/lib/system/') or inst.startswith('/usr/lib/libSystem')):
            continue
        for sm in re.finditer(rb'(?:symbols|weak-symbols|thread-local-symbols):\s*\[([^\]]*)\]', blk):
            for x in sm.group(1).split(b','):
                x = x.strip().strip(b"'").strip()
                if x:
                    syms.add(x.decode('latin1'))
    return syms


def main():
    nm, roc, host = sys.argv[1:4]
    run = lambda args: subprocess.run([nm] + args, capture_output=True, text=True).stdout
    defs, und = set(), set()
    for line in run(['-g', '--defined-only', host]).splitlines():
        p = line.split()
        if len(p) >= 3:
            defs.add(p[-1])
    for line in run(['-g', '-u', host]).splitlines():
        p = line.split()
        if p and not line.endswith(':'):
            und.add(p[-1])
    ext = {x for x in und - defs if not x.startswith('_roc_')}
    sysl = libsystem(roc)
    if not sysl:
        print('macsyms: no libSystem stub found in', roc)
        return 1
    in_sys = {x for x in ext if x in sysl}
    fw = {x for x in ext - in_sys if FRAMEWORK.match(x)}
    other = sorted(ext - in_sys - fw)
    print(f'{len(ext)} external symbols: {len(in_sys)} libSystem (roc links its stub), {len(fw)} libobjc and frameworks (the SDK\'s), {len(other)} other')
    if other:
        print('other:', ' '.join(other[:40]))
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
