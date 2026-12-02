"""The Swift runtime symbols libhost.a needs against the oldest SDK the macOS SDK promises.

A newer Swift compiler calls runtime functions that an older SDK does not export (Swift 6.2:
`swift_coroFrameAlloc`), and the user's link then fails. Exits 1 and names each undefined
`_swift_*` symbol that no stub of SDK exports. Weak references count: roc's linker refuses them
too when no stub has the name.

Usage: python3 -I scripts/macos-undefined.py MAX_SDK SDK NM_OUTPUT STUB...
SDK: the SDK's directory; its version (SDKSettings.json) may not be over MAX_SDK, because a
newer SDK would hide the problem. STUB: a path in it. NM_OUTPUT: `nm` of the archive.
"""

import json
import os
import re
import sys

# A symbol in a stub (TAPI v4 YAML or v5 JSON): a whole word, so `$ld$hide$os15.0$_swift_x` and
# `_swift_xy` are not `_swift_x`.
WORD = re.compile(r"[A-Za-z0-9_.$]+")
LINE = re.compile(r"^(?:[0-9a-fA-F]+)?\s*([A-Za-z])\s+(\S+)")


def main():
    if len(sys.argv) < 5:
        sys.exit(__doc__)
    limit, sdk, listing, stubs = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
    number = lambda v: [int(p) for p in (v.split(".") + ["0", "0"])[:2]]
    try:
        version = json.load(open(os.path.join(sdk, "SDKSettings.json")))["Version"]
    except (OSError, KeyError, ValueError) as e:
        sys.exit(f"macos-undefined: no SDK version in {sdk}: {e}")
    if number(version) > number(limit):
        sys.exit(f"macos-undefined: the SDK {sdk} is {version}, newer than the promised {limit}")
    defined, undefined = set(), set()
    for line in open(listing, errors="replace"):
        m = LINE.match(line)
        if m:
            (undefined if m.group(1) in "Uw" and not line[0].isalnum() else defined).add(m.group(2))
    need = sorted(s for s in undefined - defined if s.startswith("_swift_"))
    if not need:
        sys.exit(f"macos-undefined: {listing} has no undefined _swift_ symbol: not a listing of a Swift host")
    exports = set()
    for stub in stubs:
        path = os.path.join(sdk, stub)
        if not os.path.isfile(path):
            sys.exit(f"macos-undefined: {stub} is not in {sdk}")
        exports |= set(WORD.findall(open(path, errors="replace").read()))
    missing = [s for s in need if s not in exports]
    for s in missing:
        print(f"macos-undefined: {s}: no stub of the SDK {version} exports it", file=sys.stderr)
    if missing:
        sys.exit(1)
    print(f"macos-undefined: {len(need)} undefined _swift_ symbols, all exported by the SDK {version}")


main()
