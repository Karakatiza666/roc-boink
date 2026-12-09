#!/usr/bin/env bash
# MP1 mutant: the macOS engine adapter without `compile.misplaced = &misplaced` in `start` must
# fail tests/macos/misplaced.out (the report line of an item action outside its list is gone).
# A copy of the tree's layout (the Roc sources copied, the adapter mutated, the rest linked) builds the
# test host and the app of tests/macos/misplaced with `zig build macos-linux-test
# -Dmacos-only=misplaced`; the step diff must fail. At most 600 s.
#
# Usage: scripts/macos-misplaced-mutant.sh ZIG ROC
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
[ $# -eq 2 ] || { echo "usage: macos-misplaced-mutant.sh ZIG ROC" >&2; exit 2; }
abs() { case $1 in /*) echo "$1" ;; */*) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) command -v "$1" ;; esac; }
zig=$(abs "$1") roc=$(abs "$2")
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
m=$root/.tmp/macos-misplaced-mutant
rm -rf "$m"
mkdir -p "$m"
# link_except DIR NAME: every entry of DIR but NAME as a symlink in the copy's DIR.
link_except() {
	mkdir -p "$m/$1"
	local e n
	for e in "$root/$1"/* "$root/$1"/.[!.]*; do
		[ -e "$e" ] || continue
		n=$(basename "$e")
		case $n in .tmp | .zig-cache | zig-out | .git) continue ;; esac
		[ "$n" = "$2" ] || ln -s "$e" "$m/$1/$n"
	done
}
# Roc resolves a symlinked package to its real path ("import outside package"), so the Roc
# sources the app reads (packages, platforms/macos, tests/macos) are copies; the rest is linked.
link_except . platforms
rm -f "$m/packages" "$m/tests"
cp -r packages "$m/packages"
link_except platforms macos
link_except tests macos
cp -r tests/macos "$m/tests/macos"
mkdir -p "$m/platforms/macos"
for e in platforms/macos/*; do
	[ "$(basename "$e")" = targets ] || cp -r "$e" "$m/platforms/macos/"
done
python3 -I - "$m/platforms/macos/engine/adapter.zig" <<'PY' || exit 1
import sys
p = sys.argv[1]
s = open(p).read()
old = "            if (timed) compile.misplaced = &misplaced;\n"
assert s.count(old) == 1, "the mutant does not apply (adapter.zig changed)"
open(p, "w").write(s.replace(old, ""))
PY
cd "$m" || exit 2
if timeout 600 "$zig" build -Droc="$roc" macos-linux-test -Dmacos-only=misplaced >"$m/out.log" 2>&1; then
	cat "$m/out.log" >&2
	echo "macos-misplaced-mutant: the mutant (no compile.misplaced in start) was not killed" >&2
	exit 1
fi
grep -q "misplaced.out\|check: remove_if" "$m/out.log" || { tail -20 "$m/out.log" >&2; echo "macos-misplaced-mutant: the build failed, but not on the transcript diff" >&2; exit 1; }
echo "macos-misplaced-mutant: mutant (no compile.misplaced in start) killed: $(grep -m1 '^-check: ' "$m/out.log" || echo 'transcript differs')"
