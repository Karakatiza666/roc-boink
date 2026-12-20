#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [seconds]   Exit 0: the text is right in both builds; 1: wrong text.
# main.roc: a closure captures a record, a field of it is also an argument of the same call, an effect
# with `?` runs, then the closure reads the field. Nightly 12-17 to 12-19 free the selector text too
# early: --opt=speed and --opt=size --specialize=yes print `got reply for got reply for t t ...` with
# exit code 0. Nightly 12-16 and --opt=dev print the right text. A pin move must not bring it back.
R=$(realpath "$1"); T=${2:-300}; cd "$(dirname "$0")" || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/repro20.XXXXXX") || exit 2
trap 'rm -r "${W:?}"' EXIT
want='Failed("got reply for a selector that is long enough to live on the heap 0")'
bad=0
for o in "--opt=speed" "--opt=size --specialize=yes"; do
	rm -f "$W/q"
	# shellcheck disable=SC2086
	XDG_CACHE_HOME=$W/c timeout "$T" "$R" build $o --output="$W/q" main.roc > "$W/log" 2>&1
	got=$(timeout 60 "$W/q" 2> /dev/null | head -1)
	if [ "$got" = "$want" ]; then echo "repro 20 $o: ok"; else echo "repro 20 $o: WRONG: $got"; bad=1; fi
done
exit $bad
