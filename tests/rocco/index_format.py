#!/usr/bin/env python3
# `boink dev` reads the pack index of rocconstein with its own reader (zig/boink/src/packlook.zig). With
# another format it cannot compare the packs, and each saved texture starts the game again. So the format
# of the reader must be the version of `Pack`. tests/cove/dev.sh of rocconstein checks the reader itself.
#   python3 -I tests/rocco/index_format.py ENGINE
# ENGINE is a checkout of rocconstein.
import os, re, sys

BOINK = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def number(path, pattern):
    with open(path, encoding="utf-8") as f:
        found = re.findall(pattern, f.read(), re.M)
    if len(found) != 1:
        sys.exit(f"FAIL index format: {path} has {len(found)} lines of the form {pattern}")
    return int(found[0])


reader = os.path.join(BOINK, "zig/boink/src/packlook.zig")
pack = os.path.join(sys.argv[1], "packages/assets/Pack.roc")
reads = number(reader, r"^pub const format = (\d+);$")
writes = number(pack, r"^\tversion = (\d+)$")
if reads != writes:
    sys.exit(f"FAIL index format: {pack} writes format {writes}, and boink reads {reads}. Change `look` and `format` in {reader}")
print(f"PASS index format {reads}")
