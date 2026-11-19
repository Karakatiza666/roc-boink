#!/bin/sh
# zig build desktop-test-real (phase 12): the desktop host in real mode (wall clock,
# HTTP pool, stdin and stdout threads, the completion queue) against the local servers
# of tests/desktop/net/servers.py, plain and TLS, with the routes of routes.json.
#
#   run.sh STDIO LINES DASHBOARD SEARCH UPLOADS CHECKS SIGNUP TOOL   (linked app binaries)
#
# - stdio.roc and lines.roc as CLI programs (`--run`, no window): stdin from a file,
#   stdout compared with the golden (base URLs replaced by @BASE@/@SBASE@), exit code
#   0, and the exit check of SHP_CHECK=1 (0 live Roc allocations, 0 tasks, 0 fiber
#   stacks, one thread, the fds of the start, 0 misused completions; else exit 70).
# - tests/desktop/apps/tool.roc: stdin arrives 300 ms late (a ticker task runs meanwhile),
#   digest and clock kinds, `exit!(3)` with three tasks still running (R17: exit code 3,
#   the line after exit! dropped, within 2 s), a task error line on stderr (R12).
# - dashboard, search, uploads, checks, signup: driver scripts with `real` and `until`
#   (the driver checks the law after every step and 0 live allocations at the end).
# - Canceling in flight: the server counts the requests whose client went away; the
#   dashboard run must abort exactly 3 (asia's timeout, Reload mid-round, the exit),
#   checks 1 (typing cancels a check in its request), uploads 1 (Cancel all).
# Every process has a time limit; the servers are killed at the end.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/real-test.$$
mkdir -p "$DIR" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
STDIO=$1 LINES=$2 DASHBOARD=$3 SEARCH=$4 UPLOADS=$5 CHECKS=$6 SIGNUP=$7 TOOL=$8
PIDS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
trap cleanup EXIT INT TERM

timeout 30 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
	-subj /CN=localhost -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
	-keyout "$DIR/key.pem" -out "$DIR/cert.pem" >/dev/null 2>&1 || { echo "[real] openssl req failed"; exit 1; }

SERVERS=$ROOT/tests/desktop/net/servers.py
timeout 300 python3 -I "$SERVERS" http "$DIR/http.port" --routes "$HERE/routes.json" &
PIDS="$PIDS $!"
timeout 300 python3 -I "$SERVERS" http "$DIR/https.port" "$DIR/cert.pem" "$DIR/key.pem" --routes "$HERE/routes.json" &
PIDS="$PIDS $!"
for f in http https; do
	i=0
	while [ ! -f "$DIR/$f.port" ]; do
		i=$((i + 1))
		[ $i -gt 100 ] && { echo "[real] server $f did not start"; exit 1; }
		sleep 0.1
	done
done
BASE=http://127.0.0.1:$(cat "$DIR/http.port")
SBASE=https://127.0.0.1:$(cat "$DIR/https.port")
export SHP_CA_FILE="$DIR/cert.pem"

fails=0
bad() {
	echo "[real] FAIL: $*"
	fails=$((fails + 1))
}

# The server's count of requests whose client went away.
aborted() {
	python3 -I -c 'import sys, urllib.request; print(urllib.request.urlopen(sys.argv[1] + "/stats", timeout=5).read().decode().split("=")[1])' "$BASE"
}

# Wait (up to 3 s) until the abort count reaches `want`, then compare.
expect_aborts() { # name before want
	i=0
	while [ $(($(aborted) - $2)) -lt "$3" ] && [ $i -lt 30 ]; do
		sleep 0.1
		i=$((i + 1))
	done
	sleep 0.2
	got=$(($(aborted) - $2))
	if [ "$got" -ne "$3" ]; then bad "$1: the server saw $got aborted request(s), expected $3"; else echo "[real] $1: the server saw $got aborted request(s)"; fi
}

# A CLI program: stdin from IN (placeholders replaced), stdout compared with GOLDEN.
cli() { # name exe in golden
	sed -e "s#@BASE@#$BASE#g" -e "s#@SBASE@#$SBASE#g" "$3" > "$DIR/$1.in"
	t0=$(date +%s%N)
	SHP_CHECK=1 timeout 60 "$2" --run < "$DIR/$1.in" > "$DIR/$1.out" 2> "$DIR/$1.err"
	code=$?
	t1=$(date +%s%N)
	sed -e "s#$BASE#@BASE@#g" -e "s#$SBASE#@SBASE@#g" "$DIR/$1.out" > "$DIR/$1.norm"
	if [ $code -ne 0 ]; then
		bad "$1: exit code $code"
		cat "$DIR/$1.err"
	elif ! cmp -s "$DIR/$1.norm" "$4"; then
		bad "$1: standard output differs from $4"
		diff "$4" "$DIR/$1.norm" | head -30
	else
		echo "[real] $1 --run: output equals the golden, exit 0, $(( (t1 - t0) / 1000000 )) ms"
		grep '^\[host\] exit check' "$DIR/$1.err" | sed 's/^/[real]   /'
	fi
}

# A driver script (placeholders replaced) with `real`: every step must pass.
script() { # name exe
	sed -e "s#@BASE@#$BASE#g" -e "s#@SBASE@#$SBASE#g" "$HERE/$1.txt" > "$DIR/$1.txt"
	t0=$(date +%s%N)
	timeout 60 "$2" --script "$DIR/$1.txt" > "$DIR/$1.out" 2> "$DIR/$1.err"
	code=$?
	t1=$(date +%s%N)
	if [ $code -ne 0 ]; then
		bad "$1: script exit code $code"
		sed -e "s#$BASE#@BASE@#g" "$DIR/$1.out" | tail -20
		head -20 "$DIR/$1.err"
	else
		echo "[real] $1: $(tail -1 "$DIR/$1.out") ($(( (t1 - t0) / 1000000 )) ms)"
	fi
}

cli stdio "$STDIO" "$HERE/stdio.in" "$HERE/stdio.expected"
cli lines "$LINES" "$HERE/lines.in" "$HERE/lines.expected"
# Empty input: the program still ends with exit 0 and prints nothing.
SHP_CHECK=1 timeout 30 "$LINES" --run < /dev/null > "$DIR/empty.out" 2> "$DIR/empty.err"
code=$?
if [ $code -ne 0 ] || [ -s "$DIR/empty.out" ]; then bad "lines with empty input: exit $code"; cat "$DIR/empty.err"; else echo "[real] lines --run with empty input: exit 0, no output"; fi

# Tool mode: exit!(3) while other tasks run.
t0=$(date +%s%N)
(sleep 0.3; cat "$HERE/tool.in") | SHP_CHECK=1 timeout 30 "$TOOL" --run > "$DIR/tool.out" 2> "$DIR/tool.err"
code=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
if [ $code -ne 3 ]; then
	bad "tool: exit code $code, expected 3"
	cat "$DIR/tool.err" | grep -v '^tick$' | head -20
elif ! cmp -s "$DIR/tool.out" "$HERE/tool.expected"; then
	bad "tool: standard output differs"
	diff "$HERE/tool.expected" "$DIR/tool.out"
elif ! grep -qx 'task failed \[fails\]: Oops("on purpose")' "$DIR/tool.err" || ! grep -qx tick "$DIR/tool.err"; then
	bad "tool: standard error lacks the task error line or the ticks"
	head -20 "$DIR/tool.err"
elif [ $ms -gt 2500 ]; then
	bad "tool: took $ms ms"
else
	echo "[real] tool --run: exit 3 with 3 tasks running, output equals the golden, $(grep -cx tick "$DIR/tool.err") ticks, $ms ms"
	grep '^\[host\] exit check' "$DIR/tool.err" | sed 's/^/[real]   /'
fi

a0=$(aborted)
script dashboard "$DASHBOARD"
expect_aborts dashboard "$a0" 3
script search "$SEARCH"
a0=$(aborted)
script uploads "$UPLOADS"
expect_aborts uploads "$a0" 1
a0=$(aborted)
script checks "$CHECKS"
expect_aborts checks "$a0" 1
script signup "$SIGNUP"

if [ $fails -ne 0 ]; then
	echo "[real] $fails failure(s)"
	exit 1
fi
echo "[real] all passed"
exit 0
