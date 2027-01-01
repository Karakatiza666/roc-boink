#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [builds]   Exit 0: each build at --opt=speed is right; 1: a build fails.
# roc-lang/roc issue 14731. The host gets a value with a type `Id(User)` that does not use its parameter,
# and a function on it. Nightly 12-16 crashes in the build (5 of 5), 12-31 does not (45 of 45).
# main.roc is the repro of the issue; kept.roc has core `Js.Handle` and `DevMode.Part` in that shape.
R=$(realpath "$1"); N=${2:-3}; cd "$(dirname "$0")" || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/repro22.XXXXXX") || exit 2
trap 'rm -r "${W:?}"' EXIT
bad=0
for app in main kept; do
	good=0
	for i in $(seq "$N"); do
		rm -f "$W/o.a"
		XDG_CACHE_HOME=$W/c$i timeout 300 "$R" build --no-cache --target=x64musl --opt=speed --output="$W/o.a" $app.roc > "$W/log" 2>&1
		if [ -s "$W/o.a" ]; then good=$((good + 1)); else tail -3 "$W/log"; fi
	done
	echo "repro 22 $app.roc: $good of $N builds right"
	[ "$good" = "$N" ] || bad=1
done
exit $bad
