#!/usr/bin/env bash
# roc-ok.sh ROC ARGS...: runs `roc check`, `roc test` or `roc build`, and passes when the only warnings are
# `type shadowed`. Roc gives this warning for a type with the name of its module (`Vec3.Vec3`),
# and then ends with code 2. A run that crashed the compiler runs again with one job: the jobs of
# one build can race (roc-lang/roc#14541), never with one job.
out=$("$@" 2>&1); status=$?
case $status-$out in 132-* | 133-* | 134-* | 135-* | 136-* | 138-* | 139-* | *"in the Roc compiler"*)
	printf '%s\n' "$out" "roc-ok: the Roc compiler crashed (exit $status), so this runs again with one job: $*" >&2
	out=$("$1" "$2" --jobs=1 "${@:3}" 2>&1); status=$? ;;
esac
printf '%s\n' "$out"
[ "$status" = 2 ] || exit "$status"
all=$(grep -c '^── ●' <<< "$out")
[ "$all" -gt 0 ] && [ "$all" = "$(grep -c '^── ● type shadowed' <<< "$out")" ] && exit 0
exit 2
