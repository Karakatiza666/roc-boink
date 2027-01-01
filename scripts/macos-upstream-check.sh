#!/usr/bin/env bash
# The roc-native-macos import (docs/TEMPLATE_TARGETS.md 3.6, step T10):
#   1. every file taken from upstream starts with the line
#      `From roc-native-macos <commit>, UPL 1.0 (see platforms/macos/LICENSE-UPL)`, and its
#      commit is one of the commits of platforms/macos/UPSTREAM.md (a line
#      'Commit: `<sha>`'; the first import and the later release name a file may take);
#   2. UPSTREAM.md has a row for each such file, and each "kept" or "changed" row names a file
#      that is in the tree;
#   3. the licence files are present;
#   4. no roc-signals name is in a taken file: boink replaces the roc-signals engine, its wire
#      and its keymaps (C4), so such a name is dead code. The names are below (NAMES).
# Usage: scripts/macos-upstream-check.sh [root]. Exit 0: pass; 1: a failure, one line each.
set -u
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
cd "$root" || exit 1
up=platforms/macos/UPSTREAM.md

# roc-signals names: the project; its engine API as the upstream platform re-exposes it
# (Engine, Wire, Worker, Signal, Elem, attr_s); its wire op codes that boink does not have
# (TEMPLATE, TEXT, ATTR, PROP, MOVE and REMOVE are boink op codes too); its keymaps and
# chords; its Roc and Swift glue and entry points.
NAMES='roc-signals|roc_signals|RocSignals|\bEngine\b|EngineHost|\bSignal\(|\bElem\(|\bWire\b|\bWorker\b|\battr_s\b'
NAMES+='|\b(ELEM|TEXTNODE|SETTEXT|LISTEN|INST|HATTR|HPROP|NAV|STORAGE|GUARD|OPPORTUNITY|STARTUP_ACK|STARTUP_COMPLETE|UNSENT)\b'
NAMES+='|[Kk]eymap|\bChord\b|roc_engine_|RocGlue|SwiftGlue|roc_swift_abi'

fails=0
fail() { echo "macos-upstream: $*"; fails=$((fails + 1)); }

for f in platforms/macos/LICENSE-UPL platforms/macos/THIRD_PARTY_LICENSES.md "$up"; do
	[ -s "$f" ] || fail "$f is missing"
done
[ -s "$up" ] || exit 1
grep -q '^Copyright © 2026 Luke Boswell$' platforms/macos/LICENSE-UPL 2>/dev/null || fail "LICENSE-UPL has no upstream copyright line"

commits=$(grep -o 'Commit: `[0-9a-f]\{40\}`' "$up" | grep -o '[0-9a-f]\{40\}')
[ -n "$commits" ] || fail "$up names no 40-digit commit (a line 'Commit: \`<sha>\`')"

# The taken files: every file under the macOS paths whose first line is the header.
taken=$(grep -rlI --exclude=UPSTREAM.md -m1 '^\(//\|#\) From roc-native-macos ' platforms/macos packages/macos 2>/dev/null | sort)
[ -n "$taken" ] || fail "no file with the 'From roc-native-macos' header under platforms/macos or packages/macos"
for f in $taken; do
	first=$(head -n 1 "$f")
	re='^(//|#) From roc-native-macos ([0-9a-f]{40}), UPL 1.0 \(see platforms/macos/LICENSE-UPL\)$'
	sha=
	if [[ $first =~ $re ]]; then sha=${BASH_REMATCH[2]}; fi
	if [ -z "$sha" ] || ! printf '%s\n' "$commits" | grep -qx "$sha"; then
		fail "$f: first line is not the header with a commit of $up: $first"
	fi
	grep -q "^| \`$f\` |" "$up" || fail "$f has no row in $up"
done

# Each kept or changed row names a file in the tree.
for f in $(grep -E '^\| `[^`]+` \| [^|]+ \| (kept|changed) \|' "$up" | sed 's/^| `\([^`]*\)`.*/\1/'); do
	[ -f "$f" ] || fail "$up: row $f is kept or changed, but the file is not in the tree"
done

for f in $taken; do
	if hits=$(grep -n -P "$NAMES" "$f"); then
		while IFS= read -r h; do fail "$f:$h: a roc-signals name"; done <<< "$hits"
	fi
done

if [ $fails -eq 0 ]; then
	echo "macos-upstream: pass ($(echo "$taken" | wc -l) taken files, commits $(echo $commits))"
	exit 0
fi
exit 1
