#!/usr/bin/env python3
"""The ad-hoc code signature of a 64-bit Mach-O, checked without a Mac.

  scripts/macho-adhoc-check.py FILE

FILE must be a thin 64-bit Mach-O with an LC_CODE_SIGNATURE load command whose superblob holds a
CodeDirectory that covers the file up to the signature (codeLimit = the signature's offset), and the
hash of each page (SHA-1 or SHA-256, of the CodeDirectory's page size) must equal the file's. That is
the part of `codesign -v` that a changed or stripped binary fails; the Mac's codesign is the full
check (scripts/release-macos.sh boink-archive runs both). Exit 0 when it holds, else 1 with the reason.
"""
import hashlib
import struct
import sys

CD_MAGIC = 0xFADE0C02
SUPERBLOB_MAGIC = 0xFADE0CC0
HASHES = {1: hashlib.sha1, 2: hashlib.sha256}


def check(d):
    if len(d) < 32 or struct.unpack_from("<I", d, 0)[0] != 0xFEEDFACF:
        return "not a thin 64-bit little-endian Mach-O"
    cputype, filetype = struct.unpack_from("<I", d, 4)[0], struct.unpack_from("<I", d, 12)[0]
    if cputype != 0x0100000C:
        return "cputype 0x%x, not CPU_TYPE_ARM64" % cputype
    if filetype != 2:
        return "filetype %d, not MH_EXECUTE" % filetype
    ncmds = struct.unpack_from("<I", d, 16)[0]
    off, sig = 32, None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", d, off)
        if cmd == 0x1D:
            sig = struct.unpack_from("<II", d, off + 8)
        off += size
    if sig is None:
        return "no LC_CODE_SIGNATURE load command"
    so, ss = sig
    if so + ss > len(d) or struct.unpack_from(">I", d, so)[0] != SUPERBLOB_MAGIC:
        return "LC_CODE_SIGNATURE points at no signature superblob"
    count = struct.unpack_from(">I", d, so + 8)[0]
    cds = 0
    for i in range(count):
        o = struct.unpack_from(">II", d, so + 12 + 8 * i)[1]
        c = so + o
        if struct.unpack_from(">I", d, c)[0] != CD_MAGIC:
            continue
        cds += 1
        hoff, ncode, limit, hsize, htype, pgsz = (struct.unpack_from(">I", d, c + 16)[0], struct.unpack_from(">I", d, c + 28)[0],
                                                  struct.unpack_from(">I", d, c + 32)[0], d[c + 36], d[c + 37], d[c + 39])
        if htype not in HASHES:
            return "CodeDirectory hash type %d is not SHA-1 or SHA-256" % htype
        if limit != so:
            return "the CodeDirectory covers %d B, the signature starts at %d" % (limit, so)
        ps = 1 << pgsz
        if ncode != (limit + ps - 1) // ps:
            return "the CodeDirectory has %d page hashes for %d B" % (ncode, limit)
        for k in range(ncode):
            h = HASHES[htype](d[k * ps:min((k + 1) * ps, limit)]).digest()[:hsize]
            if h != d[c + hoff + k * hsize:c + hoff + (k + 1) * hsize]:
                return "page %d (at %d) does not match its hash in the CodeDirectory" % (k, k * ps)
    return None if cds else "the signature has no CodeDirectory"


def main(argv):
    if len(argv) != 1:
        sys.exit(__doc__)
    why = check(open(argv[0], "rb").read())
    if why:
        print("macho-adhoc-check: %s: %s" % (argv[0], why), file=sys.stderr)
        return 1
    print("macho-adhoc-check: %s: MH_MAGIC_64, CPU_TYPE_ARM64, MH_EXECUTE; ad-hoc signature, every page matches" % argv[0], file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
