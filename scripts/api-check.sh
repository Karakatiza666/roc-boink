#!/usr/bin/env bash
# API stability check (docs/gpu/improve-C-effects-tooling.md 9.5, Terrocotta's bump check):
# `roc check` the examples of an earlier release against the packages and platforms of
# the working tree. An example that checked then and fails now is a breaking change: it
# needs a version bump (VERSION in platforms/dvui/host/main.zig) and a CHANGELOG line.
#
#   scripts/api-check.sh [REF]     REF: a tag or commit (default: the newest tag, else HEAD)
#
# The old examples (examples/dvui/*.roc and examples/*.roc at REF, from `git archive`)
# go to .tmp/api-check/REF/ with their headers pointing at this tree's platforms/ and
# packages/. Each is checked at REF too (same headers, REF's own packages), so an example
# that was already broken there is not counted. Exit code: 0 compatible, 1 breaking
# (the list is printed), 2 usage. Each `roc check` runs in a capped scope.
. "$(dirname "$0")/roc-env.sh"
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
export TMPDIR="$root/.tmp/tmp"
mkdir -p "$TMPDIR"
roc="${ROC:-$root/tools/roc/roc}"
ref=${1:-$(git describe --tags --abbrev=0 2>/dev/null || echo HEAD)}
git rev-parse --verify -q "$ref^{commit}" > /dev/null || { echo "api-check: unknown ref $ref" >&2; exit 2; }
work="$root/.tmp/api-check/$(echo "$ref" | tr '/' '_')"
rm -rf "$work"
mkdir -p "$work/old" "$work/new"
# REF's whole tree (for the baseline) and its examples placed in this tree's layout.
git archive "$ref" | tar -x -C "$work/old"
# Before 2026-11-21 the DVUI platform was platforms/desktop with examples/desktop: an older
# REF's examples come from there and their platform headers are moved to platforms/dvui.
src=examples/dvui
[ -d "$work/old/examples/dvui" ] || src=examples/desktop
mkdir -p "$work/new/examples/dvui"
cp "$work"/old/$src/*.roc "$work/new/examples/dvui/" 2>/dev/null || true
cp "$work"/old/examples/*.roc "$work/new/examples/" 2>/dev/null || true
# The files an example imports (`import "assets/dot.png" as ...`), at the same relative path.
for pair in "$work/old/$src:$work/new/examples/dvui" "$work/old/examples:$work/new/examples"; do
	from=${pair%%:*} to=${pair#*:}
	for f in "$from"/*.roc; do
		[ -f "$f" ] || continue
		sed -n 's/^import[[:space:]]*"\([^"]*\)".*/\1/p' "$f" | while IFS= read -r dep; do
			mkdir -p "$(dirname "$to/$dep")"
			cp "$from/$dep" "$to/$dep" || echo "[api-check] $f imports $dep, which is not there"
		done
	done
done
# Headers: the platform and package paths point at this tree (Roc wants relative paths).
for f in "$work"/new/examples/dvui/*.roc "$work"/new/examples/*.roc; do
	[ -f "$f" ] || continue
	python3 -I - "$f" "$root" "$src" <<'PY'
import os, re, sys
f, root, src = sys.argv[1:]
d = os.path.dirname(f)
old_dir = os.path.join(root, os.path.relpath(d, os.path.join(os.path.dirname(f).split("/new/")[0], "new")))
def fix(m):
    target = os.path.normpath(os.path.join(old_dir, m.group(2)))
    if src == "examples/desktop":
        target = target.replace(os.sep + "platforms" + os.sep + "desktop", os.sep + "platforms" + os.sep + "dvui")
    return m.group(1) + os.path.relpath(target, d) + '"'
s = open(f).read()
s = re.sub(r'((?:platform\s+)?")(\.\.[^"]*?/(?:platforms|packages)/[^"]*)"', fix, s)
open(f, "w").write(s)
PY
done

check() { # file -> 0 when `roc check` finds no errors
	local log
	log=$(systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 300 "$roc" check $ROC_LOWER "$1" 2>&1)
	local code=$?
	# Exit 2 with "0 errors" is warnings only (the same quirk scripts/roc-build-app.sh handles).
	[ $code -eq 0 ] || grep -q '^0 errors' <<<"$log" || grep -q 'No errors found' <<<"$log"
}

broken=()
checked=0
for f in "$work"/new/examples/dvui/*.roc "$work"/new/examples/*.roc; do
	[ -f "$f" ] || continue
	rel=${f#"$work"/new/}
	# The baseline: the same example in REF's own tree.
	old_rel=${rel/#examples\/dvui\//$src/}
	if ! check "$work/old/$old_rel"; then
		echo "[api-check] skip $rel (does not check at $ref either)"
		continue
	fi
	checked=$((checked + 1))
	if check "$f"; then
		echo "[api-check] ok   $rel"
	else
		echo "[api-check] FAIL $rel: checked at $ref, fails against the working tree"
		broken+=("$rel")
	fi
done
if [ ${#broken[@]} -gt 0 ]; then
	echo "[api-check] ${#broken[@]} of $checked example(s) of $ref break: a breaking change. Bump VERSION (platforms/dvui/host/main.zig) and add a CHANGELOG line."
	exit 1
fi
echo "[api-check] all $checked example(s) of $ref check against the working tree: compatible"
