#!/usr/bin/env bash
# The test code rule of the macOS host library (test hooks add 0 B to a release build):
#   scripts/macos-test-symbols.sh control|release LIB [PATTERNS]
#   scripts/macos-test-symbols.sh control|release --listing NM_OUTPUT [PATTERNS]
#
#   control   LIB is a test build: every pattern matches on its own. A pattern that does not is
#             stale, and `release` would prove nothing with it.
#   release   LIB is a release build: no pattern matches.
#
# PATTERNS (default scripts/macos-test-symbols.txt): fixed strings, one a line; `#` starts a
# comment line. An empty list, an nm that fails (NM, default nm), and a listing without the
# engine's own entries are refused in both modes. --listing reads a saved nm output, so the
# rule can be tested on Linux.
set -euo pipefail

die() { echo "macos-test-symbols: $*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 2; }
[ $# -ge 2 ] || usage
mode=$1
shift
case $mode in control | release) ;; *) usage ;; esac
work=$(mktemp -d "${TMPDIR:?set TMPDIR}/test-symbols.XXXXXX")
trap 'rm -rf "$work"' EXIT
if [ "$1" = --listing ]; then
	[ $# -ge 2 ] || usage
	name=$2
	shift 2
	cp "$name" "$work/nm.txt" || die "no listing $name"
else
	name=$1
	shift
	[ -f "$name" ] || die "no $name"
	"${NM:-nm}" "$name" > "$work/nm.txt" 2> "$work/nm.err" || { head -5 "$work/nm.err" >&2; die "nm $name failed"; }
fi
patterns=${1:-$(dirname "$0")/macos-test-symbols.txt}
[ -f "$patterns" ] || die "no pattern list $patterns"
# No blank line may reach grep: an empty fixed string matches every line.
sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^#/d' -e '/^$/d' "$patterns" > "$work/patterns"
[ -s "$work/patterns" ] || die "the pattern list $patterns is empty"
[ -s "$work/nm.txt" ] || die "the nm listing of $name is empty"
grep ' T _boink_engine_' "$work/nm.txt" > "$work/engine" || die "the nm listing of $name has no boink_engine_ entry"

bad=0
while IFS= read -r p; do
	n=$(grep -cF -e "$p" "$work/nm.txt") || [ $? = 1 ] || die "the listing of $name could not be searched for $p"
	echo "macos-test-symbols: $mode: $p: $n" >&2
	case $mode in
	control) [ "$n" -gt 0 ] || { echo "macos-test-symbols: the pattern $p matches nothing in the test build (stale)" >&2; bad=1; } ;;
	release)
		if [ "$n" -ne 0 ]; then
			echo "macos-test-symbols: the release build has $n symbols of the test build ($p)" >&2
			grep -m 5 -F -e "$p" "$work/nm.txt" | sed 's/^/  /' >&2
			bad=1
		fi
		;;
	esac
done < "$work/patterns"
[ $bad -eq 0 ] || die "$mode: $name is refused"
echo "macos-test-symbols: $mode: $name passes" >&2
