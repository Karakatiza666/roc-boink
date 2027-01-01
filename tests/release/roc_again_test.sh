#!/usr/bin/env bash
# roc_in and roc_again (scripts/release-lib.sh) and scripts/roc-ok.sh with a stand-in for roc: a run that
# crashed the compiler runs again, the last time with one job. An error of roc, a limit of time and
# `roc deps` run once. Run from anywhere.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 1
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR"
w=$(mktemp -d "$TMPDIR/roc-again.XXXXXX")
trap 'rm -rf "$w"' EXIT
# The stand-in: the first $CRASHES runs crash in the way $HOW, the others write $SAYS and end with $CODE.
cat > "$w/roc" <<'FAKE'
#!/usr/bin/env bash
echo "$* home=$HOME" >> "$LOG"
if [ "$(wc -l < "$LOG")" -le "$CRASHES" ]; then
	case $HOW in
	signal) kill -SEGV $$ ;;
	handler) echo 'Segmentation fault (SIGSEGV) in the Roc compiler.' >&2; exit 1 ;;
	esac
fi
echo "$SAYS" >&2
exit "$CODE"
FAKE
chmod +x "$w/roc"
fails=0
# t NAME CRASHES HOW CODE SAYS WANT_CODE WANT_RUNS WANT_CRASH_LINES COMMAND...: WANT_RUNS has the options of each run.
t() {
	local got name=$1 want=$6 runs=$7 lines=$8 out code=0
	export CRASHES=$2 HOW=$3 CODE=$4 SAYS=$5 LOG=$w/runs
	shift 8
	: > "$LOG"
	if [ "$1" = roc-ok ]; then
		out=$(HOME=$w/home scripts/roc-ok.sh "$w/roc" "${@:2}" 2> "$w/err") || code=$?
	else
		out=$(bash -euc '. scripts/release-lib.sh; roc=$1; shift; log=$(roc_in "$@" 2>&1) || { echo "$log"; exit 9; }; echo "$log"' _ "$w/roc" "$w/home" "$@" 2> "$w/err") || code=$?
	fi
	got=$(sed -E "s/ a\.roc home=(.*)/\1/; s|$w/home||; s/^(check|build|test|deps) ?//" "$LOG" | paste -sd'|')
	if [ "$code" = "$want" ] && [ "$got" = "$runs" ] && [ "$(grep -c 'the Roc compiler crashed' "$w/err")" = "$lines" ] && { [ "$CRASHES" = 9 ] || [ "$out" = "$SAYS" ]; }; then
		echo "[roc-again-test] ok: $name"
	else
		echo "[roc-again-test] FAIL $name: exit $code, runs '$got', output '$out'" >&2
		cat "$w/err" >&2
		fails=$((fails + 1))
	fi
}
t "a crash by a signal, then a pass" 1 signal 0 'No errors found' 0 '|--no-cache' 1 check a.roc
t "a crash that roc reports, then a pass" 1 handler 0 'No errors found' 0 '|--no-cache' 1 build a.roc
t "two crashes, then a pass with one job" 2 signal 0 'No errors found' 0 '|--no-cache|--no-cache --jobs=1' 2 check a.roc
t "each run crashes" 9 signal 0 '' 9 '|--no-cache|--no-cache --jobs=1' 3 check a.roc
t "a crash, then an error of roc" 1 signal 1 '1 error and 0 warnings' 9 '|--no-cache' 1 check a.roc
t "an error of roc" 0 - 1 '1 error and 0 warnings' 9 '' 0 check a.roc
t "a limit of time" 0 - 124 'stopped' 9 '' 0 check a.roc
t "a limit of memory" 0 - 137 'stopped' 9 '' 0 build a.roc
t "another command" 9 signal 0 '' 9 '' 0 deps a.roc
t "roc-ok: a crash by a signal, then a pass" 1 signal 0 'All (3) tests passed' 0 '|--jobs=1' 1 roc-ok test a.roc
t "roc-ok: a crash that roc reports, then a pass" 1 handler 0 'No errors found' 0 '|--jobs=1' 1 roc-ok check a.roc
t "roc-ok: each run crashes" 9 signal 0 '' 139 '|--jobs=1' 1 roc-ok check a.roc
t "roc-ok: an error of roc" 0 - 1 '1 error and 0 warnings' 1 '' 0 roc-ok check a.roc
t "roc-ok: a limit of time" 0 - 124 'stopped' 124 '' 0 roc-ok test a.roc
[ "$fails" = 0 ] && echo "[roc-again-test] pass" || { echo "[roc-again-test] $fails failed" >&2; exit 1; }
