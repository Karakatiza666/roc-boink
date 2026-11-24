#!/usr/bin/env bash
# The parts of the Boink browser suite (tests/e2e/parts.txt). Run from the repo root.
#   e2e-web-parts.sh check   fail when a test is in no part or in two parts, or a line of
#                            parts.txt names a missing file or a part other than 1 or 2
#   e2e-web-parts.sh list N  the paths of part N, one per line (after the check)
# The tests are those that tests/e2e/run.roc finds: *_test.roc under tests/e2e/ and examples/.
set -euo pipefail
parts_file=tests/e2e/parts.txt
parts="1 2" # the steps e2e-web-1 and e2e-web-2 of build.zig

check() {
	local bad=0 part path extra
	declare -A seen=()
	while read -r part path extra; do
		case $part in "" | "#"*) continue ;; esac
		if [ -n "$extra" ] || [ -z "$path" ] || [[ " $parts " != *" $part "* ]]; then
			echo "$parts_file: bad line: $part $path $extra" >&2; bad=1; continue
		fi
		[ -f "$path" ] || { echo "$parts_file: $path does not exist" >&2; bad=1; }
		[ -z "${seen[$path]:-}" ] || { echo "$parts_file: $path is in two parts (${seen[$path]} and $part)" >&2; bad=1; }
		seen[$path]=$part
	done < "$parts_file"
	while read -r path; do
		[ -n "${seen[$path]:-}" ] || { echo "$parts_file: $path is in no part (add a line \"<part> $path\")" >&2; bad=1; }
	done < <(find tests/e2e examples -name '*_test.roc' | LC_ALL=C sort)
	return $bad
}

case ${1:-} in
check) check ;;
list)
	check
	[[ " $parts " == *" ${2:-} "* ]] || { echo "no part '${2:-}' (parts: $parts)" >&2; exit 1; }
	awk -v p="$2" '$1 == p { print $2 }' "$parts_file"
	;;
*) echo "usage: $0 check | list <part>" >&2; exit 2 ;;
esac
