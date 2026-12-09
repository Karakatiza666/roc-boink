#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [seconds]
# pf/App.roc: a nominal record `App(model)` with a defaulted field (`keep : ... ?? default`), the
# `requires` type of the platform in pf/. main.roc leaves `keep` out; with_keep.roc gives it.
# Each app: `roc check`, then `roc build --opt=size` to an archive, each with a fresh cache
# (XDG_CACHE_HOME in a temp dir) and a time limit. On nightly-2026-11-30-67e986d both checks
# pass and with_keep.roc builds; the build of main.roc dies with SIGSEGV in post-check monotype.
R=$(realpath "$1"); T=${2:-60}; cd "$(dirname "$0")" || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/repro17.XXXXXX") || exit 2
trap 'rm -r "${W:?}"' EXIT
"$R" version
n=0
run() { # ROC ARGS...
	n=$((n + 1))
	# The group keeps the shell's "Segmentation fault" line out of the output.
	{ XDG_CACHE_HOME=$W/cache-$n timeout "$T" "$R" "$@" > "$W/out" 2>&1; } 2> /dev/null
	rc=$?
	case $rc in 133) s=" (SIGTRAP)" ;; 139) s=" (SIGSEGV)" ;; 124) s=" (killed by timeout)" ;; *) s= ;; esac
	echo "$1 $4: exit $rc$s"
	grep -m2 -iE 'No errors found|error|segmentation|monotype' "$W/out" | sed -E "s| in [0-9.]+ ?m?s | |; s|$W|<tmp>|g"
}
for app in main.roc with_keep.roc; do
	run check --specialize=yes --no-cache "$app"
	run build --specialize=yes --opt=size "$app" --output="$W/${app%.roc}.a"
done
