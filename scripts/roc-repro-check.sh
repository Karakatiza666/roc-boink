#!/usr/bin/env bash
# The ci step roc-repros: faults of Roc nightlies from 12-17 that the pinned compiler must not have.
#   scripts/roc-repro-check.sh [ROC] [ZIG]     (defaults tools/roc/roc, tools/zig/zig)
# 1. tests/dvui/compiler-repros/20-*/run.sh: a text freed too early (roc-lang/roc issue 14093), at --opt=speed and --opt=size --specialize=yes.
# 2. lazy-fault.scm of the same folder, at --opt=speed on the native spec host: a lazy list must show 7 rows after a scroll.
# 3. tests/dvui/compiler-repros/22-*/run.sh: a crash of the build on a type that does not use its parameter (roc-lang/roc issue 14731), also with
#    core `Js.Handle` and `DevMode.Part`, the EXCEPTIONS of scripts/roc-hazards.py.
# Exit 1 when one of them is wrong. A pin move runs this step before it is accepted.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
ROC=${1:-${ROC:-tools/roc/roc}}
ZIG=${2:-${ZIG:-tools/zig/zig}}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
case $ZIG in /*) ;; *) ZIG=$ROOT/$ZIG ;; esac
mkdir -p "$ROOT/.tmp/tmp"
export TMPDIR=$ROOT/.tmp/tmp
D=tests/dvui/compiler-repros/20-closure-record-field-str-freed
rc=0
"$D/run.sh" "$ROC" || rc=1
tests/dvui/compiler-repros/22-unused-type-param/run.sh "$ROC" || rc=1
out=$ROOT/.tmp/roc-repros
rm -rf "$out"
SPEC_OPT=speed SPECS=$D/lazy-fault.scm platforms/spec/run.sh "$ROC" "$ZIG" "$out" || rc=1
[ $rc -eq 0 ] && echo "roc-repros: ok" || echo "roc-repros: FAIL (the pinned Roc compiler has a known fault)"
exit $rc
