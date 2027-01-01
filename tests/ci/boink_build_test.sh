#!/usr/bin/env bash
# boink has one module list (BK1): addModules in zig/boink/build.zig. The root build.zig and
# every script build boink, or a tool with its sources, through it. JU1 added `@import("urls")`
# to gen.zig, and the scripts that called `zig build-exe` with their own `--dep`/`-M` lists
# (package-macos.sh, since removed, package-blitz.sh, blitz.sh, dev-blitz.sh) did not build. This test fails:
#   1. when a shell script, Python script or workflow under scripts/, tests/ or .github/ calls
#      `zig build-exe`, `build-obj`, `build-lib` or `zig test` on zig/boink sources or with a
#      boink module (`-Mcore_boink=`, `-Murls=`, ...), joined over `\` line continuations. A `zig test` with no
#      `--dep` and no `-M` is no fault;
#   2. when a source of zig/boink/src imports a module by name (not a .zig file, std, builtin
#      or root) that addModules does not list, or addModules lists one that no source imports;
#   3. when the root build.zig wires one of these modules itself, not through addModules.
# It reads files only, so it takes about a second. Usage: bash tests/ci/boink_build_test.sh [ROOT]
# (ROOT: the tree to check, default this repository; the revert check of BK1 passes a copy).
set -u
ROOT=${1:-$(cd "$(dirname "$0")/../.." && pwd)}
timeout 60 python3 -I - "$ROOT" <<'PY'
import os, re, sys

root = sys.argv[1]
fails = []

def read(p):
    with open(os.path.join(root, p), encoding="utf-8", errors="replace") as f:
        return f.read()

# The module list: the pairs of addModules in zig/boink/build.zig.
bz = read("zig/boink/build.zig")
m = re.search(r"pub fn addModules\(.*?\n}\n", bz, re.S)
if not m:
    fails.append("zig/boink/build.zig has no pub fn addModules")
    listed = set()
else:
    listed = set(re.findall(r'\.\{ "([A-Za-z0-9_]+)", "[^"]+" \}', m.group(0)))
    # The options modules (build_info: the version of `boink --version`).
    listed |= set(re.findall(r'addOptions\("([A-Za-z0-9_]+)"', m.group(0)))
    # Generated modules (new_files: the templates of `boink new`, BN1).
    listed |= set(re.findall(r'addImport\("([A-Za-z0-9_]+)"', m.group(0)))
    if not listed:
        fails.append("addModules in zig/boink/build.zig lists no module")

# 2. The named imports of zig/boink/src.
imported = {}
src = os.path.join(root, "zig/boink/src")
for dirpath, _, files in os.walk(src):
    for f in sorted(files):
        if not f.endswith(".zig"):
            continue
        p = os.path.relpath(os.path.join(dirpath, f), root)
        text = read(p)
        # `@embedFile("static_table")` names a module too; a name with a dot is a file.
        embedded = [n for n in re.findall(r'@embedFile\("([^"]+)"\)', text) if "." not in n]
        for name in re.findall(r'@import\("([^"]+)"\)', text) + embedded:
            if name.endswith(".zig") or name.endswith(".zon") or name in ("std", "builtin", "root"):
                continue
            imported.setdefault(name, p)
for name, p in sorted(imported.items()):
    if name not in listed:
        fails.append(f'{p} imports "{name}", which addModules in zig/boink/build.zig does not list')
for name in sorted(listed - set(imported)):
    fails.append(f'addModules lists "{name}", which no source of zig/boink/src imports')

# 3. The root build.zig: boink's modules only through addModules.
rz = read("build.zig")
if 'addModules(' not in rz:
    fails.append("build.zig does not call addModules of zig/boink/build.zig")
for name in sorted(listed):
    if re.search(r'addAnonymousImport\("%s"' % re.escape(name), rz):
        fails.append(f'build.zig wires "{name}" itself (use addModules of zig/boink/build.zig)')

# 1. No hand build of boink's sources in a script or workflow.
mods = "|".join(re.escape(n) for n in sorted(listed | {"core_boink", "html_boink", "dvui_boink", "macos_boink", "urls"}))
hand = re.compile(r"\bbuild-(exe|obj|lib)\b|\bzig\"? test\b")
boinkish = re.compile(r"zig/boink/|-M(%s)=" % mods)
me = os.path.normpath("tests/ci/boink_build_test.sh")
for top in ("scripts", "tests", ".github"):
    for dirpath, dirs, files in os.walk(os.path.join(root, top)):
        dirs[:] = [d for d in dirs if d not in ("node_modules", ".zig-cache", "zig-out")]
        for f in sorted(files):
            if not f.endswith((".sh", ".py", ".yml", ".yaml")):
                continue
            p = os.path.normpath(os.path.relpath(os.path.join(dirpath, f), root))
            if p == me:
                continue
            lines = read(p).split("\n")
            i = 0
            while i < len(lines):
                start, cmd = i, lines[i]
                while cmd.rstrip().endswith("\\") and i + 1 < len(lines):
                    i += 1
                    cmd = cmd.rstrip()[:-1] + " " + lines[i]
                i += 1
                if cmd.lstrip().startswith("#"):
                    continue
                # A test of one source that needs no module has no list: limit.zig on macOS and Windows.
                if re.search(r"\bzig\"? test\b", cmd) and not re.search(r"--dep|-M", cmd):
                    continue
                if hand.search(cmd) and boinkish.search(cmd):
                    fails.append(f"{p}:{start + 1}: builds boink's sources with its own module list; use zig build --build-file zig/boink/build.zig")

for f in fails:
    print(f"[boink-build-test] FAIL: {f}")
print(f"[boink-build-test] {len(listed)} modules ({', '.join(sorted(listed))}), {len(imported)} imported: " + ("pass" if not fails else f"fail: {len(fails)}"))
sys.exit(1 if fails else 0)
PY
