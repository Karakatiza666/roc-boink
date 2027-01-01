# Makes the source files of the packs of the test game Cove.roc: a red cube with a texture as
# coin.glb, two short sounds, and a data file for the pack that loads later. It does not make
# coin.texture: when the picture changes, take the output of `boink-pack picture colour` for the
# second run of `Bake.runs`.
# Usage: python3 -I tests/rocco/kit/art/make.py. The output is in git.
import json, math, os, struct, zlib

here = os.path.dirname(os.path.abspath(__file__))


def png(width, height, pixel):
    chunk = lambda name, body: struct.pack(">I", len(body)) + name + body + struct.pack(">I", zlib.crc32(name + body))
    rows = b"".join(b"\0" + b"".join(bytes(pixel(x, y)) for x in range(width)) for y in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")


def wav(seconds, hertz, loud):
    rate = 8000
    body = b"".join(struct.pack("<h", int(loud * 32767 * math.sin(2 * math.pi * hertz * i / rate))) for i in range(int(seconds * rate)))
    return b"RIFF" + struct.pack("<I", 36 + len(body)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, 2 * rate, 2, 16) + b"data" + struct.pack("<I", len(body)) + body


def cube():
    at, normal, uv, index = b"", b"", b"", b""
    for face in range(6):
        axis, side = face // 2, 1 if face % 2 else -1
        for corner in range(4):
            a, b = (corner & 1) * 2 - 1, (corner >> 1) * 2 - 1
            p = [0, 0, 0]
            p[axis], p[(axis + 1) % 3], p[(axis + 2) % 3] = side, a * side, b
            n = [0, 0, 0]
            n[axis] = side
            at += struct.pack("<3f", *(0.5 * v for v in p))
            normal += struct.pack("<3f", *n)
            uv += struct.pack("<2f", corner & 1, corner >> 1)
        index += struct.pack("<6H", *(4 * face + k for k in (0, 1, 2, 2, 1, 3)))
    picture = png(4, 4, lambda x, y: (255, 20 * ((x + y) % 2), 0, 255))
    picture += b"\0" * (-len(picture) % 4)
    parts = [at, normal, uv, index, picture]
    views, start = [], 0
    for part in parts:
        views.append({"buffer": 0, "byteOffset": start, "byteLength": len(part)})
        start += len(part)
    scene = {
        "asset": {"version": "2.0"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"name": "Coin", "mesh": 0}],
        "meshes": [{"primitives": [{"attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}, "indices": 3, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0, "roughnessFactor": 1}}],
        "textures": [{"source": 0}],
        "images": [{"bufferView": 4, "mimeType": "image/png"}],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 24, "type": "VEC3", "min": [-0.5] * 3, "max": [0.5] * 3},
            {"bufferView": 1, "componentType": 5126, "count": 24, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": 24, "type": "VEC2"},
            {"bufferView": 3, "componentType": 5123, "count": 36, "type": "SCALAR"},
        ],
        "bufferViews": views,
        "buffers": [{"byteLength": start}],
    }
    text = json.dumps(scene, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    body = b"".join(parts)
    return struct.pack("<4sII", b"glTF", 2, 28 + len(text) + len(body)) + struct.pack("<I4s", len(text), b"JSON") + text + struct.pack("<I4s", len(body), b"BIN\0") + body


for name, data in {
    "cove/coin.glb": cube(),
    "cove/pling.wav": wav(0.1, 880, 0.3),
    "cove/wind.wav": wav(0.5, 110, 0.1),
    "later/words.bin": b"later",
}.items():
    open(os.path.join(here, name), "wb").write(data)
