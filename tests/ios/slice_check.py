#!/usr/bin/env python3
"""slice_check.py sim|device FILE...: every object of each ar archive (or the one Mach-O file, such as a linked app) is arm64,
and every LC_BUILD_VERSION names the slice (iOS simulator 7, iOS 2), with at least one object that has it. Exit 1 with a message on the first problem."""
import importlib.util, os, struct, sys

spec = importlib.util.spec_from_file_location("normalize", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "scripts", "release-normalize.py"))
normalize = importlib.util.module_from_spec(spec)
spec.loader.exec_module(normalize)


def build_platform(body):
    """The platform of the version command of a 64-bit Mach-O object, else None."""
    n, at = struct.unpack_from("<I", body, 16)[0], 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", body, at)
        if cmd == 0x32:
            return struct.unpack_from("<I", body, at + 8)[0]
        # LC_VERSION_MIN_IPHONEOS: Rust writes it for a device with an old minimum.
        if cmd == 0x25:
            return 2
        at += size
    return None


def main():
    want = {"sim": 7, "device": 2}[sys.argv[1]]
    for path in sys.argv[2:]:
        seen = 0
        data = open(path, "rb").read()
        for name, body in normalize.ar_members(data) if data[:8] == b"!<arch>\n" else [(os.path.basename(path), data)]:
            if body[:4] != b"\xcf\xfa\xed\xfe" or struct.unpack_from("<I", body, 4)[0] != 0x0100000C:
                sys.exit(f"slice_check: {path}({name}) is not an arm64 Mach-O object")
            got = build_platform(body)
            if got is not None:
                if got != want:
                    sys.exit(f"slice_check: {path}({name}) is for platform {got}, not {want} ({sys.argv[1]})")
                seen += 1
        if not seen:
            sys.exit(f"slice_check: {path} has no object with a platform")


main()
