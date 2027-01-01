"""pngdiff.py GOT GOLDEN: compare two 8-bit RGBA PNGs (DVUI's PNG encoder); UPDATE=1 copies GOT."""
import os
import shutil
import struct
import sys
import zlib


def read(path):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", path + ": not a PNG"
    at, idat, w, h = 8, b"", 0, 0
    while at < len(data):
        n, kind = struct.unpack(">I4s", data[at : at + 8])
        body = data[at + 8 : at + 8 + n]
        if kind == b"IHDR":
            w, h, depth, color = struct.unpack(">IIBB", body[:10])
            if (depth, color) != (8, 6):
                kind_of = {0: "grey", 2: "RGB", 3: "a palette", 4: "grey with alpha", 6: "RGBA"}.get(color, f"colour type {color}")
                sys.exit(f"[gpu] {path}: this PNG is {kind_of} of {depth} bits, and only RGBA of 8 bits is compared")
        elif kind == b"IDAT":
            idat += body
        at += 12 + n
    raw, stride, out, prev = zlib.decompress(idat), w * 4, bytearray(), bytearray(w * 4)
    for y in range(h):
        f, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - 4] if i >= 4 else 0
            b, c = prev[i], prev[i - 4] if i >= 4 else 0
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        out += line
        prev = line
    return w, h, bytes(out)


def main():
    got, golden = sys.argv[1:3]
    if os.environ.get("UPDATE") == "1":
        shutil.copy(got, golden)
        print(f"[gpu] {os.path.basename(golden)}: updated")
        return 0
    gw, gh, g = read(got)
    ow, oh, o = read(golden)
    if (gw, gh) != (ow, oh):
        print(f"[gpu] {os.path.basename(golden)}: {gw}x{gh}, the golden is {ow}x{oh}")
        return 1
    # Another Vulkan driver rounds a little differently: a pixel is off when a channel is off by more than 24.
    bad = sum(1 for i in range(0, len(g), 4) if max(abs(g[i + k] - o[i + k]) for k in range(4)) > 24)
    blank = all(g[i] == g[0] for i in range(0, len(g), 4))
    limit = gw * gh // 500
    print(f"[gpu] {os.path.basename(golden)}: {gw}x{gh}, {bad} pixel(s) off (limit {limit})")
    if blank:
        print(f"[gpu] {os.path.basename(golden)}: one color only")
        return 1
    return 0 if bad <= limit else 1


if __name__ == "__main__":
    sys.exit(main())
