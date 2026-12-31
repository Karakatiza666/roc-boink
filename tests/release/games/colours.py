# Fails when a picture of a game is missing or has one plain colour: python3 -I colours.py FILE.png
import os, sys, zlib

path = sys.argv[1]
name = os.path.basename(path)
if not os.path.exists(path):
    sys.exit(f"FAIL {name}: there is no picture")
data = open(path, "rb").read()
packed, at = b"", 8
while at < len(data):
    size = int.from_bytes(data[at : at + 4], "big")
    if data[at + 4 : at + 8] == b"IDAT":
        packed += data[at + 8 : at + 8 + size]
    at += size + 12
# The pixels of a plain picture pack to a few bytes for each row.
rows = int.from_bytes(data[20:24], "big")
values = len(set(zlib.decompress(packed)))
ok = values > 20 and len(packed) > 8 * rows
print(f"{'PASS' if ok else 'FAIL'} {name}: a picture of {len(packed)} bytes, {values} different values")
sys.exit(not ok)
