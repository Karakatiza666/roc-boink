#!/usr/bin/env bash
# scripts/release-tools.sh on the built binaries (scripts/release-tools.sh build, or build-one
# for each target): the four boink archives and their checks pass, then six mutants, each on
# a copy, must fail the check:
#   1. the aarch64-macos binary without its LC_CODE_SIGNATURE load command (unsigned);
#   2. manifest.json without the tool row of aarch64-linux;
#   3. the x86_64-linux binary with the build machine's path (the repository root) in it;
#   4. the x86_64-linux binary built without -Dversion (`boink --version` prints `boink dev`);
#   5. the x86_64-windows binary with an import of another DLL;
#   6. a boink-sound that is not the pinned one, in the build and in the release.
# Each run has a time limit. Run from the repo root: bash tests/release/tools_test.sh
. scripts/roc-env.sh
set -euo pipefail
shopt -s inherit_errexit
root=$(pwd)
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
die() { echo "[tools-test] FAIL: $*" >&2; exit 1; }
stage=$(mktemp -d "$root/.tmp/release/tools-test.XXXXXX")
trap 'rm -rf "$stage"' EXIT
trap 'exit 143' TERM
build=$root/.tmp/release-tools/build
for t in x86_64-linux aarch64-linux x86_64-windows aarch64-macos; do
  [ -d "$build/$t/bin" ] || die "no $build/$t/bin: run scripts/release-tools.sh build"
done
base=https://example.invalid/tools-test
version=$(scripts/zon-version.sh)

# run NAME [ENV...]: release-tools.sh $version (the binaries' version) into $stage/NAME, its log in $stage/NAME.log.
run() {
  local name=$1
  shift
  env "$@" timeout 300 bash scripts/release-tools.sh "$version" "$stage/$name" "$base" > "$stage/$name.log" 2>&1
}

run good || { tail -30 "$stage/good.log" >&2; die "release-tools.sh failed on the built binaries"; }
grep -q '^boink-' "$stage/good/urls.txt" 2> /dev/null && die "urls.txt has a tool row"
python3 -I - "$stage/good/manifest.json" << 'PY' || die "the tool rows of manifest.json are wrong"
import json, sys
rows = [f for f in json.load(open(sys.argv[1]))["files"] if f["kind"] == "tool"]
want = {"x86_64-linux", "aarch64-linux", "x86_64-windows", "aarch64-macos"}
assert {r["target"] for r in rows} == want and len(rows) == 4, rows
assert all(r["url"] == "https://example.invalid/tools-test/" + r["file"] for r in rows), rows
PY
for t in x86_64-linux aarch64-linux x86_64-windows aarch64-macos; do
  grep -q " boink-$version-$t.tar.gz\$" "$stage/good/SHA256SUMS" || die "SHA256SUMS has no line of $t"
done
for f in x86_64-linux aarch64-linux x86_64-windows.exe aarch64-macos x86_64-macos; do
  grep -q " boink-sound-$version-$f\$" "$stage/good/SHA256SUMS" || die "SHA256SUMS has no line of boink-sound for $f"
done
echo "[tools-test] ok: the four archives, their rows and checks"

# 1. Unsigned: the load command LC_CODE_SIGNATURE (0x1d) renamed to an unknown command.
cp -r "$build" "$stage/bin1"
python3 -I - "$stage/bin1/aarch64-macos/bin/boink" << 'PY'
import struct, sys
p = sys.argv[1]
d = bytearray(open(p, "rb").read())
at, n = 32, 0
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    cmd, size = struct.unpack_from("<II", d, at)
    if cmd == 0x1D:
        struct.pack_into("<I", d, at, 0x7FFF)
        n += 1
    at += size
assert n == 1, n
open(p, "wb").write(d)
PY
if run mut1 RELEASE_TOOLS_BIN="$stage/bin1"; then die "mutant 1: an unsigned aarch64-macos boink passed"; fi
grep -q 'no LC_CODE_SIGNATURE' "$stage/mut1.log" || { tail "$stage/mut1.log" >&2; die "mutant 1: no signature message"; }
echo "[tools-test] ok: mutant 1 (no ad-hoc signature) fails"

# 2. A target missing from the manifest.
cp -r "$stage/good" "$stage/mut2"
python3 -I - "$stage/mut2/manifest.json" << 'PY'
import json, sys
m = json.load(open(sys.argv[1]))
m["files"] = [f for f in m["files"] if f.get("target") != "aarch64-linux"]
json.dump(m, open(sys.argv[1], "w"), indent=2)
PY
if timeout 300 bash scripts/release-tools.sh check "$stage/mut2" > "$stage/mut2.log" 2>&1; then die "mutant 2: a manifest without aarch64-linux passed"; fi
grep -q 'not one of each' "$stage/mut2.log" || { tail "$stage/mut2.log" >&2; die "mutant 2: no message of the missing row"; }
echo "[tools-test] ok: mutant 2 (a target missing from the manifest) fails"

# 3. The build machine's path in the x86_64-linux binary (bytes after the ELF's end: it still runs).
cp -r "$build" "$stage/bin3"
printf '%s\0' "$root/zig/boink/src/main.zig" >> "$stage/bin3/x86_64-linux/bin/boink"
if run mut3 RELEASE_TOOLS_BIN="$stage/bin3"; then die "mutant 3: a binary with the build machine's path passed"; fi
grep -q "contains the build machine's path" "$stage/mut3.log" || { tail "$stage/mut3.log" >&2; die "mutant 3: no path message"; }
echo "[tools-test] ok: mutant 3 (the build machine's path in a binary) fails"
# 4. A release boink built without -Dversion.
cp -r "$build" "$stage/bin4"
rm -rf "$stage/bin4/x86_64-linux"
env ZIG_GLOBAL_CACHE_DIR="$root/.tmp/release-tools/zig-global-cache" timeout 300 tools/zig/zig build --build-file "$root/zig/boink/build.zig" \
  -Dtarget=x86_64-linux -Dcpu=baseline -Dstrip --prefix "$stage/bin4/x86_64-linux" --cache-dir "$stage/cache4" > "$stage/build4.log" 2>&1 \
  || { tail "$stage/build4.log" >&2; die "mutant 4: the build without -Dversion failed"; }
if run mut4 RELEASE_TOOLS_BIN="$stage/bin4"; then die "mutant 4: a boink built without -Dversion passed"; fi
grep -q "printed 'boink dev', not 'boink $version'" "$stage/mut4.log" || { tail "$stage/mut4.log" >&2; die "mutant 4: no version message"; }
echo "[tools-test] ok: mutant 4 (a boink built without -Dversion) fails"
# 5. Another DLL in the Windows binary: the name of its ntdll import changed in place.
cp -r "$build" "$stage/bin5"
python3 -I - "$stage/bin5/x86_64-windows/bin/boink.exe" << 'PY'
import sys
p = sys.argv[1]
d = open(p, "rb").read()
assert d.count(b"ntdll.dll\0") == 1, d.count(b"ntdll.dll\0")
open(p, "wb").write(d.replace(b"ntdll.dll\0", b"ntdl2.dll\0"))
PY
if run mut5 RELEASE_TOOLS_BIN="$stage/bin5"; then die "mutant 5: a boink.exe that imports another DLL passed"; fi
grep -q 'imports ntdl2.dll' "$stage/mut5.log" || { tail "$stage/mut5.log" >&2; die "mutant 5: no import message"; }
echo "[tools-test] ok: mutant 5 (boink.exe imports another DLL) fails"
# 6. Another boink-sound.
cp -r zig-out/sound "$stage/sound6"
echo >> "$stage/sound6/aarch64-macos/boink-sound"
if run mut6 RELEASE_SOUND_BIN="$stage/sound6"; then die "mutant 6: another boink-sound passed"; fi
cp -r "$stage/good" "$stage/mut6b"
echo >> "$stage/mut6b/boink-sound-$version-x86_64-windows.exe"
if timeout 300 bash scripts/release-tools.sh check "$stage/mut6b" > "$stage/mut6b.log" 2>&1; then die "mutant 6: a release with another boink-sound passed"; fi
for l in mut6 mut6b; do grep -q 'hostlib/opus/pins.zon has' "$stage/$l.log" || { tail "$stage/$l.log" >&2; die "mutant 6: no message of the hash"; }; done
echo "[tools-test] ok: mutant 6 (a boink-sound that is not the pinned one) fails"
if [ -n "${TOOLS_TEST_LOGS:-}" ]; then cp "$stage"/*.log "$TOOLS_TEST_LOGS/"; fi
echo "[tools-test] passed"
