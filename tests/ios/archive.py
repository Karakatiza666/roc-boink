#!/usr/bin/env python3
"""The arm64mac app archive of the iOS platform, and `boink ios-retag` on it
(docs/MOBILE_DEV_DESIGN.md 3.1).

  archive.py BOINK ARCHIVE MAIN_ROC OUT TAGGED

ARCHIVE is `boink build --target=arm64mac` of an app on MAIN_ROC. It is not changed: a copy
(OUT) is marked for a device and then for the simulator, and read here (not by boink).
  1. each member is a relocatable arm64 Mach-O object;
  2. the archive defines each `provides` name of MAIN_ROC, and each name that no member
     defines is a `hosted` name of MAIN_ROC or a Roc runtime name;
  3. at least TAGGED objects have LC_BUILD_VERSION, and after each retag every one of them
     has that platform (2 device, 7 simulator), minos 17.0; nothing else changes.
Exit 1 with a message on each problem."""
import re, shutil, struct, subprocess, sys

RUNTIME = {"roc_alloc", "roc_realloc", "roc_dealloc", "roc_dbg", "roc_crashed", "roc_expect_failed"}
# libSystem names that the app's code can call.
LIBSYSTEM = {"memcpy", "memmove", "memset", "bzero", "memset_pattern16", "fmod", "fmodf"}


def section(text, name):
    m = re.search(r"^\t" + name + r" \{\n(.*?)^\t\}", text, re.M | re.S)
    if not m:
        sys.exit(f"archive.py: no {name} block in the platform")
    return set(re.findall(r'^\t\t"(roc_[a-z_0-9]+)":', m.group(1), re.M))


def members(data):
    """The offset and length of each member body; the symbol table is left out."""
    if data[:8] != b"!<arch>\n":
        sys.exit("archive.py: not an archive")
    at = 8
    while at + 60 <= len(data):
        name = data[at : at + 16].decode("ascii", "replace").rstrip()
        size = int(data[at + 48 : at + 58].decode().strip())
        body, length = at + 60, size
        if name.startswith("#1/"):
            n = int(name[3:])
            name = data[body : body + n].rstrip(b"\0").decode("utf-8", "replace")
            body, length = body + n, length - n
        if name not in ("/", "//") and not name.startswith("__.SYMDEF"):
            yield body, length
        at += 60 + size + (size & 1)


def commands(data, base):
    at = base + 32
    for _ in range(struct.unpack_from("<I", data, base + 16)[0]):
        cmd, size = struct.unpack_from("<II", data, at)
        yield cmd, at
        at += size


def read(data):
    """(defined, undefined, [(platform, minos, offset of platform)] of the tagged objects)."""
    defined, undefined, tags = set(), set(), []
    for base, _ in members(data):
        magic, cpu, _, kind = struct.unpack_from("<IIII", data, base)
        if magic != 0xFEEDFACF or cpu != 0x0100000C or kind != 1:
            sys.exit(f"archive.py: a member is not a relocatable arm64 Mach-O object ({magic:#x} {cpu:#x} {kind})")
        for cmd, at in commands(data, base):
            if cmd == 0x32:
                p, minos = struct.unpack_from("<II", data, at + 8)
                tags.append((p, minos, at + 8))
            if cmd == 0x2:
                symoff, nsyms, stroff, _ = struct.unpack_from("<IIII", data, at + 8)
                for k in range(nsyms):
                    strx, ty, _, _, value = struct.unpack_from("<IBBHQ", data, base + symoff + k * 16)
                    if ty & 0xE0 or not ty & 1:
                        continue
                    start = base + stroff + strx
                    name = data[start : data.index(b"\0", start)].decode()
                    name = name[1:] if name.startswith("_") else name
                    (undefined if not ty & 0x0E and value == 0 else defined).add(name)
    return defined, undefined - defined, tags


def main():
    if len(sys.argv) != 6:
        sys.exit(__doc__)
    boink, ar, main_roc, out, want = sys.argv[1:]
    text = open(main_roc).read()
    provides, hosted = section(text, "provides"), section(text, "hosted")
    before = open(ar, "rb").read()
    defined, undefined, tags = read(before)
    bad = []
    if provides - defined:
        bad.append(f"the archive does not define the provides {sorted(provides - defined)}")
    open_refs = undefined - hosted - RUNTIME - LIBSYSTEM
    if open_refs:
        bad.append(f"the archive needs names that are not hosted or runtime: {sorted(open_refs)}")
    if len(tags) < int(want):
        bad.append(f"{len(tags)} objects have LC_BUILD_VERSION, expected {want} or more")
    shutil.copyfile(ar, out)
    for slice_, platform in (("device", 2), ("sim", 7)):
        subprocess.run([boink, "ios-retag", slice_, out], check=True)
        after = open(out, "rb").read()
        got = read(after)[2]
        wrong = [(p, minos) for p, minos, _ in got if (p, minos) != (platform, 17 << 16)]
        if wrong or len(got) != len(tags):
            bad.append(f"ios-retag {slice_}: platform and minos of the tagged objects: {[(p, m >> 16) for p, m, _ in got]}")
        # Only the 12 bytes of platform, minos and sdk of each tagged object change.
        mask = bytearray(before)
        for _, _, at in tags:
            mask[at : at + 12] = after[at : at + 12]
        if bytes(mask) != after:
            bad.append(f"ios-retag {slice_}: other bytes of the archive changed")
    for b in bad:
        print(f"archive.py: {ar}: {b}", file=sys.stderr)
    if bad:
        sys.exit(1)
    print(f"[ios-archive] {ar}: arm64, {len(provides)} provides, {len(undefined)} names for the host, {len(tags)} objects retagged")


main()
