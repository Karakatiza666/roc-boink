"""The minimum macOS version of Mach-O files (LC_BUILD_VERSION, or LC_VERSION_MIN_MACOSX),
read without Apple's tools, so it runs on Linux too (scripts/release-macos.sh host-check).

Usage: python3 -I scripts/macos-minos.py MAX FILE...
FILE: a thin arm64 Mach-O, or an ar archive of them. Prints the count of each version. Exits 1
when a version is over MAX, when a program has none, when an archive has no member with one, or
for another machine or platform. An archive member without a version is counted, not refused.
"""

import collections
import struct
import sys


def version(n):
    return (n >> 16, n >> 8 & 255)


def minos(data):
    """(version or None, problem or None) of a Mach-O."""
    if data[:4] != b"\xcf\xfa\xed\xfe":
        return None, "not a thin 64-bit Mach-O"
    cpu, = struct.unpack_from("<I", data, 4)
    if cpu != 0x0100000C:
        return None, f"cputype {cpu:#x} is not arm64"
    ncmds, = struct.unpack_from("<I", data, 16)
    at = 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, at)
        if cmd == 0x32:  # LC_BUILD_VERSION
            platform, low = struct.unpack_from("<II", data, at + 8)
            return version(low), None if platform == 1 else f"platform {platform} is not macOS"
        if cmd == 0x24:  # LC_VERSION_MIN_MACOSX
            return version(struct.unpack_from("<I", data, at + 8)[0]), None
        if size < 8:
            return None, "a load command is malformed"
        at += size
    return None, None


def members(data):
    at = 8
    while at + 60 <= len(data):
        name = data[at : at + 16].decode().rstrip()
        size = int(data[at + 48 : at + 58])
        body = data[at + 60 : at + 60 + size]
        at += 60 + size + (size & 1)
        if name.startswith("#1/"):  # a BSD long name, before the body
            n = int(name[3:])
            name, body = body[:n].rstrip(b"\0").decode(), body[n:]
        if not name.startswith(("__.SYMDEF", "/")) or body[:4] == b"\xcf\xfa\xed\xfe":
            yield name, body


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    limit = tuple(int(p) for p in (sys.argv[1] + ".0").split(".")[:2])
    bad = []
    for path in sys.argv[2:]:
        data = open(path, "rb").read()
        archive = data[:8] == b"!<arch>\n"
        seen, none = collections.Counter(), 0
        for name, body in members(data) if archive else [(path, data)]:
            v, problem = minos(body)
            if problem:
                bad.append(f"{path}: {name}: {problem}")
            elif v is None:
                none += 1
            else:
                seen[v] += 1
                if v > limit:
                    bad.append(f"{path}: {name}: minos {v[0]}.{v[1]} is over {sys.argv[1]}")
        if not seen or (none and not archive):
            bad.append(f"{path}: no minimum macOS version")
        text = ", ".join(f"{a}.{b} ({n})" for (a, b), n in sorted(seen.items())) or "none"
        print(f"macos-minos: {path}: minos {text}; without one: {none}")
    for b in bad:
        print("macos-minos:", b, file=sys.stderr)
    sys.exit(1 if bad else 0)


main()
