#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [seconds]
# Query.roc: core's query cache before the F11 fix (an opaque `Query(a, e)` over a `Dict` of
# records). main.roc keeps `a` (a first load started) and makes `b = a.finished(...)` from it,
# then prints both. `finished` matches on `entries.get(key)` in its own body, then `insert`s and
# calls `evict`. The interpreter prints `A Loading`; `--opt=speed --specialize=yes` prints
# `A Ready("ann")`: the insert of `finished` changed the dictionary that `a` still holds.
R=$(realpath "$1"); T=${2:-120}; cd "$(dirname "$0")" || exit 2
W=$(mktemp -d "${TMPDIR:-/tmp}/repro19.XXXXXX") || exit 2
trap 'rm -r "${W:?}"' EXIT
"$R" version
echo "interpreter:"; XDG_CACHE_HOME=$W/c0 timeout "$T" "$R" main.roc 2>&1 | grep -E '^[A-E] '
for o in "--opt=dev --specialize=yes" "--opt=speed --specialize=no" "--opt=speed --specialize=yes" "--opt=size --specialize=yes"; do
	XDG_CACHE_HOME=$W/c1 timeout "$T" "$R" build $o --output="$W/q" main.roc > "$W/log" 2>&1
	echo "$o: $("$W/q" | head -1)"
done
