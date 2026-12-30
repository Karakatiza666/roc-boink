#!/usr/bin/env python3
"""The license checks fail when they must (scripts/licenses-check.py, scripts/blitz-licenses.py):
each mutant is one change of a copy of the tree in .tmp/licenses-test, and each must fail with its own
message. Run from the repo root: python3 -I tests/release/licenses_test.py [--crates]
--crates adds the mutants of scripts/blitz-licenses.py (cargo, after scripts/blitz.sh sources)."""
import os
import shutil
import subprocess
import sys

ROOT = os.getcwd()
DIR = os.path.join(ROOT, ".tmp/licenses-test")
CHECK = [sys.executable, "-I", os.path.join(ROOT, "scripts/licenses-check.py")]
fails = 0


def verdict(name, r, want):
    """want: None for a pass, else a text of the message."""
    global fails
    ok = r.returncode == 0 if want is None else r.returncode == 1 and want in r.stderr
    fails += not ok
    print(f"[licenses-test] {'ok' if ok else 'FAIL'}: {name}" + ("" if ok else f": exit {r.returncode}, {r.stderr.strip()[:300]!r}"))


def replace(path, old, new):
    text = open(os.path.join(DIR, path)).read()
    assert old in text, (path, old)
    open(os.path.join(DIR, path), "w").write(text.replace(old, new))


def mutant(name, path, change, want):
    at = os.path.join(DIR, path)
    saved = open(at).read()
    change(at)
    verdict(name, subprocess.run(CHECK, cwd=DIR, capture_output=True, text=True, timeout=60), want)
    open(at, "w").write(saved)


def edit(old, new):
    return lambda at: replace(os.path.relpath(at, DIR), old, new)


shutil.rmtree(DIR, ignore_errors=True)
git = lambda *a: subprocess.run(["git", *a], capture_output=True, text=True, check=True).stdout
for f in git("ls-files", "hostlib", "platforms/ios", "platforms/android", "platforms/web", "platforms/macos", "packages", "examples", "tests/e2e", "scripts", "licenses", "platforms/blitz/licenses", "zig/boink/licenses", "platforms/blitz/host/Cargo.lock", "LICENSE", "THIRD_PARTY_NOTICES.md", ".gitignore").splitlines():
    if os.path.isfile(f):
        os.makedirs(os.path.dirname(os.path.join(DIR, f)), exist_ok=True)
        shutil.copyfile(f, os.path.join(DIR, f))
# The check asks git which files are tracked and ignored: the copy is a repository of its own.
subprocess.run(["git", "init", "-q", DIR], check=True)
subprocess.run(["git", "-C", DIR, "add", "--force", "."], check=True)

JOY = "licenses/joy/README.md"
TSV = "platforms/blitz/licenses/sources.tsv"
verdict("the tree as it is passes", subprocess.run(CHECK, cwd=DIR, capture_output=True, text=True, timeout=60), None)
mutant("a missing notice in a shipped file", "hostlib/mem.zig", edit("licenses/joy", "licenses"), "hostlib/mem.zig: licenses/joy/README.md lists it")
mutant("a missing notice in an example", "examples/todomvc_l3/app.roc", edit("licenses/joy", "licenses"), "examples/todomvc_l3/app.roc: ")
mutant("a notice that does not say changed, in a spec", "examples/todomvc_l3/specs/add.scm", edit("licenses/joy/), changed", "licenses/joy/)"), "examples/todomvc_l3/specs/add.scm: ")
mutant("a missing notice in a page", "examples/spa/www/index.html", edit("licenses/joy", "licenses"), "examples/spa/www/index.html: ")
mutant("a missing notice in a script", "scripts/bench.mjs", edit("licenses/joy", "licenses"), "scripts/bench.mjs: ")
mutant("a missing row", JOY, edit("| `hostlib/mem.zig` |", "| hostlib/mem.zig |"), "hostlib/mem.zig: has a Joy notice but")
mutant("a missing row of an example", JOY, edit("| `examples/spa/www/index.html` |", "| examples/spa |"), "examples/spa/www/index.html: names licenses/joy as a copy, but")
mutant("a row twice", JOY, edit("| `hostlib/roc.zig` |", "| `hostlib/mem.zig` |"), "lists a path twice")
mutant("a row of a missing path", JOY, edit("| `examples/ports_l3/app.roc` |", "| `examples/ports_gone/app.roc` |"), "lists examples/ports_gone/app.roc, which does not exist")
mutant("a missing path", "examples/ports_l3/app.roc", os.remove, "lists examples/ports_l3/app.roc, which does not exist")
mutant("another holder line", "LICENSE", edit("Heorhii Bulakh", "Nobody"), "LICENSE: another holder line")
mutant("a crate version that the lock file does not have", TSV, edit("wuff\t0.2.10", "wuff\t0.2.9"), "wuff 0.2.9 is not in the lock file")
mutant("a missing crate text", "platforms/blitz/licenses/MPL-2.0.txt", os.remove, "no text MPL-2.0.txt for stylo")
mutant("an old notice file of a platform", "platforms/web/NOTICES.md", edit("Niclas", "Nobody"), "platforms/web/NOTICES.md is not what")
mutant("a missing notice file of a platform", "platforms/ios/NOTICES.md", os.remove, "platforms/ios/NOTICES.md is not what")
mutant("a missing file of the boink archive", "zig/boink/licenses/musl-COPYRIGHT", os.remove, "zig/boink/licenses/README.md lists zig/boink/licenses/musl-COPYRIGHT")

mutant("the macOS file does not name a text", "platforms/macos/THIRD_PARTY_LICENSES.md", edit("musl-COPYRIGHT", "musl"), "platforms/macos/THIRD_PARTY_LICENSES.md does not name musl-COPYRIGHT")


# The macOS platform bundle (scripts/release-macos.sh licenses): a missing text fails the bundle.
def sdk(name, want):
    out = os.path.join(DIR, ".tmp/sdk")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    verdict(name, subprocess.run(["bash", os.path.join(DIR, "scripts/release-macos.sh"), "licenses", out], cwd=DIR, capture_output=True, text=True, timeout=60), want)


sdk("the macOS platform bundle has its license texts", None)
text = os.path.join(DIR, "zig/boink/licenses/llvm-LICENSE.TXT")
os.rename(text, text + ".gone")
sdk("the macOS platform bundle without the LLVM text", "no license text zig/boink/licenses/llvm-LICENSE.TXT (for licenses/boink/llvm-LICENSE.TXT)")
os.rename(text + ".gone", text)

if "--crates" in sys.argv:
    tsv = open(TSV).read()
    crates = [sys.executable, "-I", "scripts/blitz-licenses.py", "--check"]

    def crate(name, text, want):
        path = os.path.join(DIR, "sources.tsv")
        open(path, "w").write(text)
        verdict(name, subprocess.run([*crates, path], capture_output=True, text=True, timeout=120), want)

    crate("the crates as they are pass", tsv, None)
    for c in ("stylo\t0.24.0\tMPL-2.0.txt\n", "spirv\t0.4.0+sdk-1.4.341.0\tgfx-rs-rspirv-8afc3d0ac8e1\n"):
        assert c in tsv
        crate(f"a crate with no text ({c.split()[0]})", tsv.replace(c, ""), f"{c.split()[0]} {c.split()[1]} (")
    crate("a text that is not there", tsv.replace("nicoburns-wuff-0bb77cb34481", "gone"), "wuff 0.2.10 (MIT): no license text")
    crate("a row for a crate that has its text", tsv + "ring\t0.17.14\tMPL-2.0.txt\n", "ring 0.17.14 is not in the host's graph, or")
    # A cargo that has wayland-protocols-plasma in the tree again.
    fake = os.path.join(DIR, "cargo")
    real = os.environ.get("CARGO") or os.path.expanduser("~/.cargo/bin/cargo")
    open(fake, "w").write(f'#!/bin/sh\n"{real}" "$@" || exit $?\n[ "$1" != tree ] || echo "wayland-protocols-plasma v0.3.12"\n')
    os.chmod(fake, 0o755)
    r = subprocess.run(crates, capture_output=True, text=True, timeout=120, env={**os.environ, "CARGO": fake})
    verdict("wayland-protocols-plasma in the crate graph", r, "wayland-protocols-plasma 0.3.12 is in the host's graph")

    # The names of KDE's protocols in an object.
    def objects(name, data, want):
        path = os.path.join(DIR, "libhost.a")
        open(path, "wb").write(data)
        verdict(name, subprocess.run([*crates[:-1], "--objects", path], capture_output=True, text=True, timeout=60), want)

    objects("an object without KDE names", b"!<arch>\n\0wl_surface\0org_kde_\0backend_kde_x\0", None)
    for n in ("org_kde_kwin_blur_manager", "org_kde_kwin_server_decoration", "zkde_screencast_unstable_v1", "kde_output_device_v2"):
        objects(f"an object with {n}", b"!<arch>\n\0" + n.encode() + b"_interface\0", n)
print(f"[licenses-test] {'fail' if fails else 'pass'}" + (f": {fails}" if fails else ""))
sys.exit(1 if fails else 0)
