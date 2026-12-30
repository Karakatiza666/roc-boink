#!/usr/bin/env bash
# roc-ok.sh ROC ARGS...: runs `roc check`, `roc test` or `roc build`, and passes when the only warnings are
# `type shadowed`. Roc gives this warning for a type with the name of its module (`Vec3.Vec3`),
# and then ends with code 2. A run that crashed the compiler runs again with one job: the jobs of
# one build can race (roc-lang/roc#14541), never with one job.
out=$("$@" 2>&1); status=$?
if [[ $out == *"in the Roc compiler"* ]]; then
	echo "roc-ok: the Roc compiler crashed, so this runs again with one job: $*" >&2
	out=$("$1" "$2" --jobs=1 "${@:3}" 2>&1); status=$?
fi
printf '%s\n' "$out"
[ "$status" = 2 ] || exit "$status"
all=$(grep -c '^── ●' <<< "$out")
[ "$all" -gt 0 ] && [ "$all" = "$(grep -c '^── ● type shadowed' <<< "$out")" ] && exit 0
exit 2
