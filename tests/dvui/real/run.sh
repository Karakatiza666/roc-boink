#!/bin/sh
# zig build dvui-test-real (phase 12): the desktop host in real mode (wall clock,
# HTTP pool, stdin and stdout threads, the completion queue) against the local servers
# of tests/dvui/net/servers.py, plain and TLS, with the routes of routes.json.
#
#   run.sh ROC STDIO LINES DASHBOARD SEARCH UPLOADS CHECKS SIGNUP TOOL CHAT TICKER WSPROBE FSPROBE PURELOOP STOREPROBE STOREWATCH DBPROBE SQLITE
#
# ROC is the compiler (it builds tests/spec/emit.roc); SQLITE is
# libboink_sqlite; the rest are linked app binaries: the
# script apps (dashboard, search, uploads, checks, signup, chat, ticker) with the spec host
# (`main_spec.zig`), the --run programs with the release host.
#
# - stdio.roc and lines.roc as CLI programs (`--run`, no window): stdin from a file,
#   stdout compared with the golden (base URLs replaced by @BASE@/@SBASE@), exit code
#   0, and the exit check of BOINK_CHECK=1 (0 live Roc allocations, 0 tasks, 0 fiber
#   stacks, one thread, the fds of the start, 0 misused completions; else exit 70).
# - tests/dvui/apps/tool.roc: stdin arrives 300 ms late (a ticker task runs meanwhile),
#   digest and clock kinds, `exit!(3)` with three tasks still running (R17: exit code 3,
#   the line after exit! dropped, within 2 s), a task error line on stderr (R12).
# - dashboard, search, uploads, checks, signup: specs (NAME.scm, docs/BOINK_SPECS.md 6.8,
#   SP4b) with `(host real)` and `until` on the DVUI spec driver (the law after every step,
#   the end clean: 0 live allocations, tasks, nodes); the verdict lines equal NAME.verdict.
# - Canceling in flight: the server counts the requests whose client went away; the
#   dashboard run must abort exactly 3 (asia's timeout, Reload mid-round, the exit),
#   checks 1 (typing cancels a check in its request), uploads 1 (Cancel all).
# - chat and ticker (phase 13): specs against servers.py in ws mode with the
#   scripted peers of ws_routes.json (HTTP routes on the same port), over ws:// and
#   wss://; after both, the server's /wsstats must list exactly the Close codes the apps
#   sent: 1001 for every socket whose scope ended (kraken turned off, and each socket at
#   the exit), nothing for the sockets the server closed. Each script run ends with
#   0 live allocations, 0 tasks, one thread and the fds of the start.
# - tests/dvui/apps/wsprobe.roc (`--run`, ws:// and wss://): every WebSocket kind
#   against the echo path, stdout compared with wsprobe.expected; its close!(1000) and
#   two scope ends (1001) show in /wsstats too.
# - tests/dvui/apps/fsprobe.roc (`--run`, batch 3C): files, a watch, child processes (a
#   canceled run and a scope end kill their child), timers, env, open and notify through fake
#   programs on PATH, the clipboard, a headless chooser, Io.restrict, HTTP max_bytes; stdout
#   compared with fsprobe.expected, and the exit check (threads 1, fds as at the start).
# - Batch 3C errors users can see: tool's task failure also lands in its log file
#   ($XDG_STATE_HOME/<app>/log); `--boink-trace=FILE.json` writes a Chrome trace that parses,
#   with a span per task; tests/dvui/apps/pureloop.roc: a task in a pure loop is stopped
#   after 5 s under --boink-check and the app goes on; a hole crash on the main stack writes a
#   crash file (message, last events, live tasks).
# - tests/dvui/apps/storeprobe.roc (`--run`, ST1b): storage on the real host, started twice with
#   XDG_DATA_HOME under the run's directory: the second start reads what the first wrote
#   (`$XDG_DATA_HOME/storeprobe/boink-storage.json`: a turn's write on the job pool, the
#   exit's flush), the file is the JSON the design names (keys sorted, escapes); a third
#   start over a file that is not JSON renames it `.bad`, says so on stderr and starts empty.
# - tests/dvui/apps/storewatch.roc (`--script`, ST9): two processes of one app on one storage
#   file; the first takes the second's writes and removal through the `storage` subscription
#   and fires nothing for its own.
# - tests/dvui/apps/dbprobe.roc (`--run`): core Sqlite: a database in the app's data folder
#   (`$XDG_DATA_HOME/<app>/notes.db`), refused names, a transaction and a statement that a
#   cancel stops, a database that its scope's end closes; stdout equals dbprobe.expected.
#   The host has no SQLite in it: the library is beside the program, and without it `open!`
#   is `NotHere`.
# Every process has a time limit; the servers are killed at the end. A signal (a caller's
# time limit) ends the run after the clean-up.
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
DIR=$ROOT/.tmp/real-test.$$
mkdir -p "$DIR" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
ROC=$1
shift
STDIO=$1 LINES=$2 DASHBOARD=$3 SEARCH=$4 UPLOADS=$5 CHECKS=$6 SIGNUP=$7 TOOL=$8 CHAT=$9 TICKER=${10} WSPROBE=${11} FSPROBE=${12} PURELOOP=${13} STOREPROBE=${14} STOREWATCH=${15} DBPROBE=${16} SQLITE=${17}
# Log files (applog.zig) of every --run go here, not to the user's ~/.local/state.
export XDG_STATE_HOME="$DIR/state"
PIDS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
# A trap on a signal that does not exit returns to the script: exit, so EXIT cleans up.
trap cleanup EXIT
trap 'echo "[real] stopped by SIGTERM"; exit 143' TERM
trap 'echo "[real] stopped by SIGINT"; exit 130' INT

# The specs' step lines for the DVUI driver (tests/spec/emit.roc --driver), placeholders kept.
timeout 300 "$ROC" build $ROC_LOWER --output="$DIR/emit" "$ROOT/tests/spec/emit.roc" > "$DIR/emit.build" 2>&1 ||
	{ cat "$DIR/emit.build"; echo "[real] tests/spec/emit.roc did not build"; exit 1; }
mkdir -p "$DIR/lines"
(cd "$ROOT" && timeout 60 "$DIR/emit" --host dvui --driver --out "$DIR/lines" tests/dvui/real/*.scm) > "$DIR/emit.out" 2>&1 ||
	{ cat "$DIR/emit.out"; echo "[real] emit failed"; exit 1; }

timeout 30 openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 \
	-subj /CN=localhost -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
	-keyout "$DIR/key.pem" -out "$DIR/cert.pem" >/dev/null 2>&1 || { echo "[real] openssl req failed"; exit 1; }

SERVERS=$ROOT/tests/dvui/net/servers.py
timeout 300 python3 -I "$SERVERS" http "$DIR/http.port" --routes "$HERE/routes.json" &
PIDS="$PIDS $!"
timeout 300 python3 -I "$SERVERS" http "$DIR/https.port" "$DIR/cert.pem" "$DIR/key.pem" --routes "$HERE/routes.json" &
PIDS="$PIDS $!"
timeout 300 python3 -I "$SERVERS" ws "$DIR/ws.port" --routes "$HERE/ws_routes.json" &
PIDS="$PIDS $!"
timeout 300 python3 -I "$SERVERS" ws "$DIR/wss.port" "$DIR/cert.pem" "$DIR/key.pem" --routes "$HERE/ws_routes.json" &
PIDS="$PIDS $!"
for f in http https ws wss; do
	i=0
	while [ ! -f "$DIR/$f.port" ]; do
		i=$((i + 1))
		[ $i -gt 100 ] && { echo "[real] server $f did not start"; exit 1; }
		sleep 0.1
	done
done
BASE=http://127.0.0.1:$(cat "$DIR/http.port")
SBASE=https://127.0.0.1:$(cat "$DIR/https.port")
WSBASE=http://127.0.0.1:$(cat "$DIR/ws.port")
WSSBASE=https://127.0.0.1:$(cat "$DIR/wss.port")
export BOINK_CA_FILE="$DIR/cert.pem"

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
	BOINK_CHECK=1 timeout 60 "$2" --run < "$DIR/$1.in" > "$DIR/$1.out" 2> "$DIR/$1.err"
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

# A spec's lines (placeholders replaced) on the spec host: the verdict lines (the URLs back to
# their placeholders) must equal its golden NAME.verdict (scripts/spec-verdict.sh) and the end
# be clean. `spec NAME EXE [TAG WSBASE]`: WSBASE is the base that @WSBASE@ stands for.
spec() { # name exe [tag wsbase]
	local out=$DIR/$1${3:+-$3}
	sed -e "s#@SBASE@#$SBASE#g" -e "s#@BASE@#$BASE#g" -e "s#@WSBASE@#${4:-@WSBASE@}#g" "$DIR/lines/$1.txt" > "$out.txt"
	t0=$(date +%s%N)
	(cd "$ROOT" && timeout 60 "$2" --boink-spec "$out.txt") > "$out.raw" 2> "$out.err"
	code=$?
	sed -e "s#${4:-@WSBASE@}#@WSBASE@#g" -e "s#$SBASE#@SBASE@#g" -e "s#$BASE#@BASE@#g" "$out.raw" > "$out.out"
	t1=$(date +%s%N)
	if [ $code -gt 1 ]; then
		bad "$1${3:+ ($3)}: the spec driver exited $code (the end was not clean, or a crash)"
		tail -20 "$out.out"
		head -20 "$out.err"
	elif ! (cd "$ROOT" && scripts/spec-verdict.sh dvui "tests/dvui/real/$1.scm" "$out.out"); then
		bad "$1${3:+ ($3)}: the verdict lines differ from tests/dvui/real/$1.verdict"
		head -20 "$out.err"
	else
		echo "[real] $1${3:+ ($3)}: $(tail -1 "$out.out"); $(grep '^\[host\] exit check' "$out.err" | sed 's/^\[host\] //') ($(( (t1 - t0) / 1000000 )) ms)"
	fi
}

cli stdio "$STDIO" "$HERE/stdio.in" "$HERE/stdio.expected"
cli lines "$LINES" "$HERE/lines.in" "$HERE/lines.expected"
# Empty input: the program still ends with exit 0 and prints nothing.
BOINK_CHECK=1 timeout 30 "$LINES" --run < /dev/null > "$DIR/empty.out" 2> "$DIR/empty.err"
code=$?
if [ $code -ne 0 ] || [ -s "$DIR/empty.out" ]; then bad "lines with empty input: exit $code"; cat "$DIR/empty.err"; else echo "[real] lines --run with empty input: exit 0, no output"; fi

# Tool mode: exit!(3) while other tasks run.
t0=$(date +%s%N)
(sleep 0.3; cat "$HERE/tool.in") | BOINK_CHECK=1 timeout 30 "$TOOL" --run > "$DIR/tool.out" 2> "$DIR/tool.err"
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

# Batch 3C: the log file got tool's task failure.
if grep -q 'task failed \[fails\]: Oops("on purpose")' "$DIR/state/$(basename "$TOOL")/log" 2>/dev/null; then
	echo "[real] tool: the task failure is in its log file"
else
	bad "tool: no task failure line in $DIR/state/$(basename "$TOOL")/log"
fi

# Batch 3C: --boink-trace=FILE.json (Chrome trace events) of the same run.
(sleep 0.3; cat "$HERE/tool.in") | timeout 30 "$TOOL" --boink-run --boink-trace="$DIR/tool.json" > /dev/null 2> "$DIR/tool-json.err"
if python3 -I -c '
import json, sys
t = json.load(open(sys.argv[1]))["traceEvents"]
b = [e for e in t if e.get("ph") == "B" and e.get("cat") == "task"]
e = [e for e in t if e.get("ph") == "E" and e.get("cat") == "task"]
w = [e for e in t if e.get("cat") == "wait"]
names = {x["name"] for x in b}
assert {"main", "ticker", "never", "fails"} <= names, names
assert len(e) == len(b), (len(b), len(e))
assert len(w) > 10
print(len(t), len(b), len(w))
' "$DIR/tool.json" > "$DIR/tool-json.txt" 2>&1; then
	echo "[real] tool --boink-trace=FILE.json: events, task spans, wait spans: $(cat "$DIR/tool-json.txt")"
else
	bad "tool --boink-trace=FILE.json: $(tail -3 "$DIR/tool-json.txt")"
fi

# Batch 3C: the pure-loop stop (--boink-check) and the crash file.
BOINK_CHECK=1 timeout 30 "$PURELOOP" --run > "$DIR/pureloop.out" 2> "$DIR/pureloop.err"
code=$?
if [ $code -ne 0 ] || ! grep -qx 'alive after the stop' "$DIR/pureloop.out" || ! grep -q 'task crashed \[spin\]: ran 5 s without a host call' "$DIR/pureloop.err" || ! grep -q 'exit check: code 0' "$DIR/pureloop.err"; then
	bad "pureloop: exit $code"
	cat "$DIR/pureloop.out" "$DIR/pureloop.err" | head -20
else
	echo "[real] pureloop --run: the spinning task stopped after 5 s, the app went on, exit 0"
	grep '^\[host\] exit check' "$DIR/pureloop.err" | sed 's/^/[real]   /'
fi
timeout 30 "$PURELOOP" --run crash > "$DIR/crash.out" 2> "$DIR/crash.err"
code=$?
crashfile=$(ls "$DIR/state/$(basename "$PURELOOP")"/crash-*.txt 2>/dev/null | head -1)
if [ $code -ne 3 ] || [ -z "$crashfile" ] || ! grep -q 'a hole crashed on purpose' "$crashfile" || ! grep -q '^  t1 \[spin\]' "$crashfile" || ! grep -q 'FATAL: roc_crashed' "$DIR/state/$(basename "$PURELOOP")/log"; then
	bad "pureloop crash: exit $code, crash file '${crashfile}'"
	cat "$DIR/crash.err" | head -10
	[ -n "$crashfile" ] && cat "$crashfile"
else
	echo "[real] pureloop crash: exit 3, crash file with the message, $(grep -c '^  t[0-9]' "$crashfile") event/task lines, log line"
fi

# ST1b: the local storage file, kept across two starts; a bad file renamed.
store_run() { # N: one start of storeprobe; its stdout in store-N.out
	XDG_DATA_HOME="$DIR/xdg-store" BOINK_APP_NAME=storeprobe BOINK_CHECK=1 \
		timeout 30 "$STOREPROBE" --run > "$DIR/store-$1.out" 2> "$DIR/store-$1.err"
}
store_lines() { # RUNS: what one start prints after RUNS starts before it
	printf 'runs before: %s\nlocal keys: bin,quote,runs\nsession keys: tab,tab2\nrelease of no handle: 4\nbin set: 200, flushed yes\nbin get: 177,5,0,0,0,0,0,0,0\nbin missing: 7, text read: 6\ndurable: 1\nclear session: 200, keys: \n' "$1"
}
store_file=$DIR/xdg-store/storeprobe/boink-storage.json
store_json=$(printf '{\n  "bin": "sQUAAAAAAAAA",\n  "quote": "a \\"b\\"\\n\\\\c",\n  "runs": "2"\n}')
store_run 1; c1=$?
store_run 2; c2=$?
if [ $c1 -ne 0 ] || [ $c2 -ne 0 ]; then
	bad "storeprobe: exit codes $c1, $c2"
	cat "$DIR/store-1.err" "$DIR/store-2.err" | head -20
elif [ "$(cat "$DIR/store-1.out")" != "$(store_lines 0)" ] || [ "$(cat "$DIR/store-2.out")" != "$(store_lines 1)" ]; then
	bad "storeprobe: the second start did not read what the first kept"
	head "$DIR/store-1.out" "$DIR/store-2.out"
elif [ "$(cat "$store_file")" != "$store_json" ]; then
	bad "storeprobe: $store_file is not the JSON it should be"
	cat "$store_file"
else
	echo "[real] storeprobe --run twice: the second start read runs 1 and the file is the sorted JSON object; exit 0 both"
	grep '^\[host\] exit check' "$DIR/store-2.err" | sed 's/^/[real]   /'
fi
echo 'not json' > "$store_file"
store_run 3; c3=$?
if [ $c3 -ne 0 ] || [ "$(cat "$DIR/store-3.out")" != "$(store_lines 0)" ] || [ "$(cat "$store_file.bad" 2>/dev/null)" != "not json" ] || ! grep -q '^\[host\] storage: .* renamed to .*\.bad' "$DIR/store-3.err"; then
	bad "storeprobe: a bad file: exit $c3"
	cat "$DIR/store-3.out" "$DIR/store-3.err" | head -20
else
	echo "[real] storeprobe --run over a bad file: renamed .bad, a line on stderr, the area empty"
fi

# Two processes, one storage file (ST9): process A (storewatch-a.txt, `--script` with `real`) takes
# the changes that the short processes B1 to B3 (storewatch-b.txt) write to
# <data dir>/boink-storage.json through the `storage` subscription of `View.persist`: a value of
# the same size (v1 to v2), a value after A's own removal, a removal. A's own writes (a set, a
# removal) fire nothing: its note stays empty. Every wait is bounded: A's script has a time limit
# per step and the process 60 s; B's 20 s; a sync waits at most 10 s for a line of A's output.
WD=$DIR/watch-data
mkdir -p "$WD/storewatch"
# Written as the host writes it, so v1 to v2 is a change of the same size (a size-only watcher misses it).
printf '{\n  "shared": "v1"\n}\n' > "$WD/storewatch/boink-storage.json"
await_ok() { # N: A's output has the line "ok N:" within 10 s
	i=0
	while ! grep -q "^ok $1:" "$DIR/watch-a.out" 2>/dev/null; do
		i=$((i + 1))
		kill -0 "$A_PID" 2>/dev/null || return 1
		[ $i -gt 100 ] && return 1
		sleep 0.1
	done
}
watch_b() { # EXPECT ACTION AFTER-LINE
	await_ok "$3" || { bad "storewatch: process A did not reach its line $3 (see watch-a.out)"; return 1; }
	sed -e "s#@EXPECT@#$1#" -e "s#@ACTION@#$2#" "$HERE/storewatch-b.txt" > "$DIR/watch-b-$2.txt"
	XDG_DATA_HOME="$WD" BOINK_APP_NAME=storewatch timeout 20 "$STOREWATCH" --script "$DIR/watch-b-$2.txt" > "$DIR/watch-b-$2.out" 2> "$DIR/watch-b-$2.err" || { bad "storewatch: process B ($2) failed"; cat "$DIR/watch-b-$2.out"; return 1; }
}
XDG_DATA_HOME="$WD" BOINK_APP_NAME=storewatch timeout 60 "$STOREWATCH" --script "$HERE/storewatch-a.txt" > "$DIR/watch-a.out" 2> "$DIR/watch-a.err" &
A_PID=$!
PIDS="$PIDS $A_PID"
if watch_b v1 set-v2 5 && watch_b none set-v3 12 && watch_b v3 forget 14; then
	if wait "$A_PID"; then
		echo "[real] storewatch: a second process's write (same size), a write after our removal and a removal reached the first through the storage subscription; its own set and removal fired nothing ($(tail -1 "$DIR/watch-a.out"))"
	else
		bad "storewatch: process A failed"
		cat "$DIR/watch-a.out"
		head -20 "$DIR/watch-a.err"
	fi
else
	kill "$A_PID" 2>/dev/null
	cat "$DIR/watch-a.out"
	head -20 "$DIR/watch-a.err"
fi

# Batch 3C: files, processes, timers, desktop, Io.restrict, max_bytes.
mkdir -p "$DIR/fsprobe-work" "$DIR/bin"
printf '#!/bin/sh\necho "$@" >> "%s/launched.txt"\n' "$DIR" > "$DIR/bin/xdg-open"
# A notification with the title "fail" is one that the tool cannot show.
printf '#!/bin/sh\n[ "$2" = fail ] && exit 1\necho "$@" >> "%s/launched.txt"\n' "$DIR" > "$DIR/bin/notify-send"
chmod +x "$DIR/bin/xdg-open" "$DIR/bin/notify-send"
t0=$(date +%s%N)
PATH="$DIR/bin:$PATH" XDG_DATA_HOME="$DIR/xdg-data" BOINK_APP_NAME=fsprobe BOINK_CHOOSER=/picked/file.txt BOINK_CHECK=1 \
	timeout 60 "$FSPROBE" --run "$DIR/fsprobe-work" "$BASE" > "$DIR/fsprobe.out" 2> "$DIR/fsprobe.err"
code=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
if [ $code -ne 0 ]; then
	bad "fsprobe: exit code $code"
	cat "$DIR/fsprobe.out" "$DIR/fsprobe.err" | head -40
elif ! cmp -s "$DIR/fsprobe.out" "$HERE/fsprobe.expected"; then
	bad "fsprobe: standard output differs"
	diff "$HERE/fsprobe.expected" "$DIR/fsprobe.out"
elif ! grep -q "a waiting notification was not shown" "$DIR/state/fsprobe/log"; then
	bad "fsprobe: the log file does not name the waiting notification that failed"
else
	echo "[real] fsprobe --run: output equals the golden, exit 0, $ms ms"
	grep '^\[host\] exit check' "$DIR/fsprobe.err" | sed 's/^/[real]   /'
fi

# Core Sqlite on the real host: the database files stay in the data folder.
if nm "$DBPROBE" | grep -q ' sqlite3_'; then
	bad "dbprobe: SQLite is linked into the host"
fi
mkdir -p "$DIR/db"
cp "$DBPROBE" "$DIR/db/dbprobe"
XDG_DATA_HOME="$DIR/xdg-db" BOINK_APP_NAME=dbprobe timeout 60 "$DIR/db/dbprobe" --run > "$DIR/dbprobe-none.out" 2>&1
grep -q '^open .*boink_sqlite library is not in this app' "$DIR/dbprobe-none.out" || {
	bad "dbprobe without libboink_sqlite: open! is not NotHere"
	head -20 "$DIR/dbprobe-none.out"
}
cp "$SQLITE" "$DIR/db/libboink_sqlite.so"
XDG_DATA_HOME="$DIR/xdg-db" BOINK_APP_NAME=dbprobe BOINK_CHECK=1 \
	timeout 60 "$DIR/db/dbprobe" --run > "$DIR/dbprobe.out" 2> "$DIR/dbprobe.err"
code=$?
if [ $code -ne 0 ]; then
	bad "dbprobe: exit code $code"
	cat "$DIR/dbprobe.out" "$DIR/dbprobe.err" | head -40
elif ! cmp -s "$DIR/dbprobe.out" "$HERE/dbprobe.expected"; then
	bad "dbprobe: standard output differs"
	diff "$HERE/dbprobe.expected" "$DIR/dbprobe.out"
elif [ ! -s "$DIR/xdg-db/dbprobe/notes.db" ]; then
	bad "dbprobe: no notes.db in the data folder"
else
	echo "[real] dbprobe --run: output equals the golden, notes.db in the data folder, exit 0"
	grep '^\[host\] exit check' "$DIR/dbprobe.err" | sed 's/^/[real]   /'
fi

a0=$(aborted)
spec dashboard "$DASHBOARD"
expect_aborts dashboard "$a0" 3
spec search "$SEARCH"
a0=$(aborted)
spec uploads "$UPLOADS"
expect_aborts uploads "$a0" 1
a0=$(aborted)
spec checks "$CHECKS"
expect_aborts checks "$a0" 1
spec signup "$SIGNUP"

# The Close codes the server received, sorted (it records them after the closing handshake).
wsstats() { # base
	python3 -I -c 'import sys, urllib.request, ssl; c = ssl.create_default_context(cafile=sys.argv[2]); print("".join(sorted(urllib.request.urlopen(sys.argv[1] + "/wsstats", timeout=5, context=c if sys.argv[1].startswith("https") else None).read().decode().splitlines(True))), end="")' "$1" "$DIR/cert.pem"
}

WANT_CLOSES='/c/ws/chat 1001
/c/ws/presence 1001
/echo 1000
/echo 1001
/echo 1001
/t/binance/ws 1001
/t/coinbase/ws 1001
/t/kraken/ws 1001
/t/kraken/ws 1001'
for tls in plain tls; do
	if [ $tls = plain ]; then base=$WSBASE; else base=$WSSBASE; fi
	# A spec with @WSBASE@ replaced by the base (http: ws://, https: wss://).
	spec chat "$CHAT" $tls "$base"
	spec ticker "$TICKER" $tls "$base"
	t0=$(date +%s%N)
	wsurl=$(echo "$base" | sed -e 's#^http:#ws:#' -e 's#^https:#wss:#')
	BOINK_CHECK=1 timeout 60 "$WSPROBE" --run "$wsurl" > "$DIR/wsprobe-$tls.out" 2> "$DIR/wsprobe-$tls.err"
	code=$?
	t1=$(date +%s%N)
	if [ $code -ne 0 ]; then
		bad "wsprobe ($tls): exit code $code"
		cat "$DIR/wsprobe-$tls.out" "$DIR/wsprobe-$tls.err" | head -30
	elif ! cmp -s "$DIR/wsprobe-$tls.out" "$HERE/wsprobe.expected"; then
		bad "wsprobe ($tls): standard output differs"
		diff "$HERE/wsprobe.expected" "$DIR/wsprobe-$tls.out"
	else
		echo "[real] wsprobe --run ($tls): output equals the golden, exit 0, $(( (t1 - t0) / 1000000 )) ms"
		grep '^\[host\] exit check' "$DIR/wsprobe-$tls.err" | sed 's/^/[real]   /'
	fi
	sleep 0.3
	got=$(wsstats "$base")
	if [ "$got" != "$WANT_CLOSES" ]; then
		bad "ws ($tls): the server saw these Close codes:"
		echo "$got"
	else
		echo "[real] ws ($tls): the server saw 1001 from every socket whose scope ended (kraken off, wsprobe's two scopes, 5 at the exits), wsprobe's 1000, none from the sockets it closed"
	fi
done

if [ $fails -ne 0 ]; then
	echo "[real] $fails failure(s)"
	exit 1
fi
echo "[real] all passed"
exit 0
