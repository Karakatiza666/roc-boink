#!/usr/bin/env python3
# The DLLs that a PE32+ file imports, against the list that it may import.
# Usage: python3 -I scripts/pe-imports.py FILE DLL...  (names compare without case)
# Prints the imported names; exit 1 when one is not in the list, or the file has no import.
import struct
import sys


def imports(d):
    pe = struct.unpack_from("<I", d, 0x3C)[0]
    if d[:2] != b"MZ" or d[pe : pe + 4] != b"PE\0\0":
        sys.exit("pe-imports: not a PE file")
    nsections = struct.unpack_from("<H", d, pe + 6)[0]
    opt = pe + 24
    if struct.unpack_from("<H", d, opt)[0] != 0x20B:
        sys.exit("pe-imports: not a PE32+ file")
    ndirs = struct.unpack_from("<I", d, opt + 108)[0]
    table = opt + struct.unpack_from("<H", d, pe + 20)[0]
    sections = [struct.unpack_from("<IIII", d, table + 40 * i + 8) for i in range(nsections)]

    def at(rva):
        for vsize, va, rsize, offset in sections:
            if va <= rva < va + max(vsize, rsize):
                return offset + rva - va
        sys.exit(f"pe-imports: no section holds the address {rva:#x}")

    names = []
    # Data directory 1: the import table (20 B a row, the name at 12); 13: delay imports (32 B, at 4).
    for index, size, name_at in ((1, 20, 12), (13, 32, 4)):
        rva = struct.unpack_from("<I", d, opt + 112 + 8 * index)[0] if index < ndirs else 0
        if not rva:
            continue
        row = at(rva)
        while any(d[row : row + size]):
            name = at(struct.unpack_from("<I", d, row + name_at)[0])
            names.append(d[name : d.index(b"\0", name)].decode("ascii"))
            row += size
    return names


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("usage: pe-imports.py FILE DLL...")
    with open(sys.argv[1], "rb") as f:
        found = imports(f.read())
    print(" ".join(found))
    allowed = {a.lower() for a in sys.argv[2:]}
    other = [n for n in found if n.lower() not in allowed]
    if other or not found:
        sys.exit(f"pe-imports: {sys.argv[1]} imports {', '.join(other) or 'nothing'}; allowed: {', '.join(sys.argv[2:])}")
