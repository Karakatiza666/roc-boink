"""Writes a PPM picture (P6, 8 bits) as a PNG file.

Usage: python3 -I scripts/ppm-png.py IN.ppm OUT.png
"""
import struct
import sys
import zlib


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


with open(sys.argv[1], "rb") as f:
    magic, size, depth, pixels = f.read().split(b"\n", 3)
width, height = map(int, size.split())
if (magic, depth, len(pixels)) != (b"P6", b"255", 3 * width * height):
    sys.exit(f"ppm-png: {sys.argv[1]} is not an 8-bit P6 file")
rows = b"".join(b"\0" + pixels[y * width * 3:(y + 1) * width * 3] for y in range(height))
with open(sys.argv[2], "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)))
    f.write(chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
