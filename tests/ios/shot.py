#!/usr/bin/env python3
"""The opacity of red text on white in screenshots of the simulator (BMP files in the order of time). Usage: shot.py FILE...
Passes when a screenshot in the middle of the fade has a middle value and a later one is opaque."""
import struct
import sys


def red(path):
    with open(path, "rb") as f:
        d = f.read()
    at, = struct.unpack_from("<I", d, 10)
    w, h, _, bits = struct.unpack_from("<iiHH", d, 18)
    size = bits // 8
    row = (w * size + 3) // 4 * 4
    top = 0
    for y in range(0, abs(h), 2):
        line = d[at + y * row:at + y * row + w * size]
        b, g, r = line[0::size * 2], line[1::size * 2], line[2::size * 2]
        top = max([top] + [x - max(a, c) for x, a, c in zip(r, g, b) if x > 200 and x - a > top])
    return top / 255


values = [red(p) for p in sys.argv[1:]]
for p, v in zip(sys.argv[1:], values):
    print(f"{p.rsplit('/', 1)[-1]}: opacity {v:.3f}")
middle = [v for v in values if 0.1 < v < 0.9]
ok = bool(middle) and max(values[values.index(middle[-1]):]) > 0.95
print("shot: " + (f"pass: {len(middle)} in the middle of the fade" if ok else "FAIL: no middle value, or the end is not opaque"))
sys.exit(0 if ok else 1)
