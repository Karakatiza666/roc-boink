#!/usr/bin/env bash
# usage: ./run.sh path/to/roc [rounds] [seconds]
# main.roc and Tiny.roc: boink's output for a template whose one hole has a syntax error (`{n +}`),
# reduced. Each round has a fresh cache of its own (XDG_CACHE_HOME in a temp dir): a copy with
# `n + 1` builds, then this one is built the same way, with the web platform's dev flavor
# (--replace-dep platforms/web/main.roc platforms/web/dev.roc, as `boink dev` builds) at --opt=dev.
# On nightly-2026-11-30-67e986d roc then dies with SIGSEGV in post-check `monotype` (exit 139) and
# prints no error report in about 2 of 3 rounds (a race: the other rounds report the errors; with
# --no-cache it never crashed). Last, `roc check` of the same file reports the syntax error (exit 1).
R=$(realpath "$1"); N=${2:-5}; T=${3:-120}; cd "$(dirname "$0")" || exit 2
P=$(cd ../../../../platforms/web && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/repro15.XXXXXX") || exit 2
# The good copy sits beside this directory, so its relative package paths hold; removed at the end.
G=../.repro15-good.$$
trap 'rm -r "${W:?}" "${G:?}" 2>/dev/null' EXIT
mkdir -p "$G" && cp main.roc Tiny.roc "$G/" && sed -i 's/(n +)/(n + 1)/' "$G/Tiny.roc"
"$R" version
dev_build() { # DIR OUT LOG
	(cd "$1" && timeout "$T" "$R" build --specialize=yes --opt=dev --target=wasm32 --wasm-stack-size=1048576 \
		--replace-dep "$P/main.roc" "$P/dev.roc" --output="$2" main.roc > "$3" 2>&1)
}
crashes=0
for i in $(seq 1 "$N"); do
	export XDG_CACHE_HOME=$W/cache-$i
	dev_build "$G" "$W/good.wasm" "$W/good.out"; g=$?
	dev_build . "$W/out.wasm" "$W/build.out"; rc=$?
	s=$(grep -c 'Segmentation fault' "$W/build.out")
	[ "$s" -gt 0 ] && crashes=$((crashes + 1))
	echo "round $i: good copy exit $g; build exit $rc$([ $rc -eq 124 ] && echo " (killed by timeout)"), $s SIGSEGV line(s), $(grep -c '── ✗' "$W/build.out") error report(s)"
	[ "$s" -gt 0 ] && [ "$crashes" -eq 1 ] && grep -m1 -A2 'Work in progress' "$W/build.out"
done
echo "build: SIGSEGV in $crashes of $N rounds"
timeout "$T" "$R" check --specialize=yes main.roc > "$W/check.out" 2>&1
rc=$?
echo "check: exit $rc, $(grep -c '── ✗' "$W/check.out") error report(s)"
grep -m1 '── ✗' "$W/check.out"
