#!/usr/bin/env bash
# roc-ok.sh ROC ARGS...: runs `roc check`, `roc test` or `roc build`, and passes when the only warnings are
# `type shadowed`. Roc gives this warning for a type with the name of its module (`Vec3.Vec3`),
# and then ends with code 2.
out=$("$@" 2>&1); status=$?
printf '%s\n' "$out"
[ "$status" = 2 ] || exit "$status"
all=$(grep -c '^── ●' <<< "$out")
[ "$all" -gt 0 ] && [ "$all" = "$(grep -c '^── ● type shadowed' <<< "$out")" ] && exit 0
exit 2
