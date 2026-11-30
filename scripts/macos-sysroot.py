"""The link sysroot of the macOS platform (scripts/macos.sh sysroot).

roc's linker takes `<inputs_dir>/macos-sysroot` as its -syslibroot and links every
library stub it finds there, so the sysroot must hold exactly the stubs the host
needs, not the whole SDK (whose other frameworks are for other architectures or not
allowed clients). This copies from the Mac's own SDK the given root stubs and every
stub they re-export, transitively, at their SDK paths (with the SDK's symbolic links on
the way, such as `Foundation.framework/Foundation.tbd` and `Versions/Current`), so
the linker resolves each re-export by its install name.

Usage: python3 -I scripts/macos-sysroot.py SDK OUT ROOT_TBD...
(ROOT_TBD: a path inside the SDK, such as usr/lib/libSystem.tbd).
"""

import os
import re
import shutil
import sys

# An install name in a stub: `/usr/...` or `/System/...` (TAPI v4 YAML or v5 JSON).
PATH = re.compile(r"""['"]?(/(?:usr|System)/[A-Za-z0-9_+.\-/]+)""")


def mirror(sdk, out, rel, depth=0):
    """Copy `rel` (inside the SDK) to `out`, recreating each symbolic link on its path.
    Returns the real file's path inside the SDK."""
    if depth > 16:
        sys.exit(f"macos-sysroot: too many symbolic links at {rel}")
    parts = rel.split("/")
    for i in range(len(parts)):
        cur = "/".join(parts[: i + 1])
        src = os.path.join(sdk, cur)
        if os.path.islink(src):
            dst = os.path.join(out, cur)
            if not os.path.lexists(dst):
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                os.symlink(os.readlink(src), dst)
            target = os.path.normpath(os.path.join(os.path.dirname(cur), os.readlink(src)))
            rest = "/".join(parts[i + 1 :])
            return mirror(sdk, out, target + ("/" + rest if rest else ""), depth + 1)
    src = os.path.join(sdk, rel)
    if not os.path.isfile(src):
        sys.exit(f"macos-sysroot: {rel} is not in {sdk}")
    dst = os.path.join(out, rel)
    if not os.path.exists(dst):
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
    return rel


def stub_of(sdk, install):
    """The SDK stub of an install name: the name with `.tbd`, or `.dylib` as `.tbd`."""
    rel = install.lstrip("/")
    tries = [rel + ".tbd"]
    if rel.endswith(".dylib"):
        tries.insert(0, rel[: -len(".dylib")] + ".tbd")
    for t in tries:
        if os.path.exists(os.path.join(sdk, t)):
            return t
    return None


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    sdk, out, roots = sys.argv[1], sys.argv[2], sys.argv[3:]
    if os.path.lexists(out):
        if os.path.islink(out) or os.path.isfile(out):
            os.remove(out)
        else:
            shutil.rmtree(out)
    os.makedirs(out)
    todo = list(roots)
    seen = set()
    missing = []
    while todo:
        rel = todo.pop()
        real = mirror(sdk, out, rel)
        if real in seen:
            continue
        seen.add(real)
        text = open(os.path.join(sdk, real), encoding="utf-8", errors="replace").read()
        for install in sorted(set(PATH.findall(text))):
            stub = stub_of(sdk, install)
            if stub is None:
                # The stub's own install name has a stub (this one); anything else is a gap.
                if os.path.normpath(os.path.join(sdk, real)) != os.path.normpath(os.path.join(sdk, install.lstrip("/") + ".tbd")):
                    missing.append(f"{install} (named by {real})")
                continue
            todo.append(stub)
    print(f"macos-sysroot: {len(seen)} stubs in {out}")
    for rel in sorted(seen):
        print(f"  {rel}")
    if missing:
        # An install name with no stub: reported (the linker says if it needs one).
        print("macos-sysroot: names with no stub in the SDK:")
        for m in sorted(set(missing)):
            print(f"  {m}")


main()
