#!/bin/sh
# The Blitz platform's real IO (milestone M4, docs/gpu/blitz-design.md 6; the port of
# tests/dvui/real/run.sh): the Rust host in real mode (HTTP pool, WebSocket threads, files,
# processes, the stdin and stdout threads, the completion queue) against the local servers
# of tests/dvui/net/servers.py, plain and TLS, with the routes of tests/dvui/real/routes.json
# and ws_routes.json. No external network.
#
#   run.sh BINDIR    BINDIR holds the linked apps: stdio lines tool fsprobe wsprobe storeprobe storewatch openprobe
#                    (the html ports in tests/blitz/real/apps), links (tests/blitz/links),
#                    opener (tests/blitz/opener) and dashboard search uploads checks signup chat ticker (tests/blitz/sched/apps)
#
# - stdio and lines as CLI programs (`--boink-run`, no window): stdin from a file, stdout
#   compared with the DVUI golden (base URLs replaced by @BASE@/@SBASE@), exit code 0, and
#   the exit check of BOINK_CHECK=1 (0 live Roc allocations, 0 tasks, one thread, the fds of
#   the start, 0 misused completions; else exit 70).
# - tool: stdin arrives 300 ms late (a ticker task runs meanwhile), digest and clock kinds,
#   `exit!(3)` with three tasks still running (R17: exit code 3, the line after exit!
#   dropped, within 2.5 s), a task error line on stderr (R12).
# - fsprobe: files, a watch (inotify, or polling when no instance is left), child processes
#   (a canceled run and a scope end kill their child), timers, env, open and notify through
#   fake programs on PATH, the in-memory clipboard, a headless chooser (BOINK_CHOOSER),
#   Io.restrict, HTTP max_bytes.
# - openprobe: what reaches `xdg-open` and `notify-send` (fake programs on PATH that write
#   their arguments down), for texts with a leading `-` and with a shell's characters (OP2).
# - links (tests/blitz/links): a link clicked with no window opens nothing (DF5).
# - opener (tests/blitz/opener): what open and notify start is never killed and does not hold
#   the app up (OP3).
# - storeprobe: local storage in <data dir>/boink-storage.json across two starts, the session
#   area in memory, a save through the save chooser, a bad file kept as `.bad` (ST1c).
# - storewatch: two processes of one app on one storage file; the first takes the second's writes
#   and removal through the `storage` subscription and fires nothing for its own (ST9).
# - dashboard, search, uploads, checks, signup: task scripts (`--script`, the text DOM) with
#   `real` and `until`; the driver checks the law after every step and 0 live allocations at
#   the end. Canceling in flight: the server counts the requests whose client went away; the
#   dashboard run must abort exactly 3 (asia's timeout, Reload mid-round, the exit), checks 1
#   (typing cancels a check in its request), uploads 1 (Cancel all).
# - search-ui: the harness (`--boink-ui`: a real Blitz document, keys typed into the field)
#   against the same server: debounce, the request over the HTTP pool, a 503.
# - chat and ticker: task scripts against servers.py in ws mode with the scripted peers of
#   ws_routes.json, over ws:// and wss://; wsprobe (`--boink-run`): every WebSocket kind
#   against the echo path (the roc-websocket feature records of `WebSocket.ops`). After the
#   three, the server's /wsstats must list exactly the Close codes the apps sent: 1001 for
#   every socket whose scope ended, wsprobe's 1000, nothing for the sockets the server closed.
#
# TLS: a test CA and a leaf certificate for 127.0.0.1 made now (rustls refuses a CA
# certificate as a server's own, so the DVUI suite's single self-signed one does not do);
# BOINK_CA_FILE names the CA. Every process has a time limit; the servers are killed at the end.
# A signal (a caller's time limit) ends the run after the clean-up, and a server that is gone
# ends it with its name: no check runs against servers that are not there.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
BIN=$1
DIR=$ROOT/.tmp/blitz-real.$$
mkdir -p "$DIR" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
DV=$ROOT/tests/dvui/real
PIDS=""
SERVERS=""
cleanup() {
	for p in $PIDS; do kill "$p" 2>/dev/null; done
	wait 2>/dev/null
	rm -rf "$DIR"
}
# A trap on a signal that does not exit returns to the script: exit, so EXIT cleans up.
trap cleanup EXIT
trap 'echo "[real] stopped by SIGTERM"; exit 143' TERM
trap 'echo "[real] stopped by SIGINT"; exit 130' INT

# Before each check: every server still runs (name:pid in SERVERS), else stop with its name.
need_servers() {
	for sp in $SERVERS; do
		kill -0 "${sp#*:}" 2>/dev/null || { echo "[real] FAIL: the ${sp%%:*} server is gone (its output is above): the remaining checks need it"; exit 1; }
	done
}

ossl() { timeout 30 openssl "$@" > /dev/null 2>&1 || { echo "[real] openssl $1 failed"; exit 1; }; }
ossl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 2 -subj /CN=boink-test-ca \
	-addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
	-keyout "$DIR/ca.key" -out "$DIR/ca.pem"
ossl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj /CN=localhost -keyout "$DIR/key.pem" -out "$DIR/leaf.csr"
printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n' > "$DIR/leaf.ext"
ossl x509 -req -in "$DIR/leaf.csr" -CA "$DIR/ca.pem" -CAkey "$DIR/ca.key" -CAcreateserial -days 2 -extfile "$DIR/leaf.ext" -out "$DIR/cert.pem"

PY_SERVERS=$ROOT/tests/dvui/net/servers.py
timeout 300 python3 -I "$PY_SERVERS" http "$DIR/http.port" --routes "$DV/routes.json" &
PIDS="$PIDS $!" SERVERS="$SERVERS http:$!"
timeout 300 python3 -I "$PY_SERVERS" http "$DIR/https.port" "$DIR/cert.pem" "$DIR/key.pem" --routes "$DV/routes.json" &
PIDS="$PIDS $!" SERVERS="$SERVERS https:$!"
timeout 300 python3 -I "$PY_SERVERS" ws "$DIR/ws.port" --routes "$DV/ws_routes.json" &
PIDS="$PIDS $!" SERVERS="$SERVERS ws:$!"
timeout 300 python3 -I "$PY_SERVERS" ws "$DIR/wss.port" "$DIR/cert.pem" "$DIR/key.pem" --routes "$DV/ws_routes.json" &
PIDS="$PIDS $!" SERVERS="$SERVERS wss:$!"
for f in http https ws wss; do
	i=0
	while [ ! -s "$DIR/$f.port" ]; do
		i=$((i + 1))
		need_servers
		[ $i -gt 100 ] && { echo "[real] FAIL: the $f server did not start in 10 s"; exit 1; }
		sleep 0.1
	done
done
BASE=http://127.0.0.1:$(cat "$DIR/http.port")
SBASE=https://127.0.0.1:$(cat "$DIR/https.port")
WSBASE=http://127.0.0.1:$(cat "$DIR/ws.port")
WSSBASE=https://127.0.0.1:$(cat "$DIR/wss.port")
export BOINK_CA_FILE="$DIR/ca.pem"

fails=0
passes=0
bad() {
	echo "[real] FAIL: $*"
	fails=$((fails + 1))
}
good() {
	echo "[real] $*"
	passes=$((passes + 1))
}

# The server's count of requests whose client went away, into ABORTED (not in a subshell, so
# that a missing server stops the run).
aborted() {
	need_servers
	ABORTED=$(python3 -I -c 'import sys, urllib.request; print(urllib.request.urlopen(sys.argv[1] + "/stats", timeout=5).read().decode().split("=")[1])' "$BASE") \
		|| { echo "[real] FAIL: the http server did not answer /stats"; exit 1; }
}

# Wait (up to 3 s) until the abort count reaches `want`, then compare.
expect_aborts() { # name before want
	i=0
	aborted
	while [ $((ABORTED - $2)) -lt "$3" ] && [ $i -lt 30 ]; do
		sleep 0.1
		i=$((i + 1))
		aborted
	done
	sleep 0.2
	aborted
	got=$((ABORTED - $2))
	if [ "$got" -ne "$3" ]; then bad "$1: the server saw $got aborted request(s), expected $3"; else good "$1: the server saw $got aborted request(s)"; fi
}

# The clock in ns (GNU date; macOS's date has no %N, M7).
now_ns() { case $(date +%N) in *N) python3 -c 'import time; print(time.time_ns())' ;; *) date +%s%N ;; esac; }

# A CLI program: stdin from IN (placeholders replaced), stdout compared with GOLDEN.
cli() { # name exe in golden
	need_servers
	sed -e "s#@BASE@#$BASE#g" -e "s#@SBASE@#$SBASE#g" "$3" > "$DIR/$1.in"
	t0=$(now_ns)
	BOINK_CHECK=1 timeout 60 "$2" --boink-run < "$DIR/$1.in" > "$DIR/$1.out" 2> "$DIR/$1.err"
	code=$?
	t1=$(now_ns)
	sed -e "s#$BASE#@BASE@#g" -e "s#$SBASE#@SBASE@#g" "$DIR/$1.out" > "$DIR/$1.norm"
	if [ $code -ne 0 ]; then
		bad "$1: exit code $code"
		cat "$DIR/$1.err"
	elif ! cmp -s "$DIR/$1.norm" "$4"; then
		bad "$1: standard output differs from $4"
		diff "$4" "$DIR/$1.norm" | head -30
	else
		good "$1 --boink-run: output equals the golden, exit 0, $(( (t1 - t0) / 1000000 )) ms"
		grep '^\[host\] exit check' "$DIR/$1.err" | sed 's/^/[real]   /'
	fi
}

# A task script (placeholders replaced) with `real`: every step must pass.
script() { # name exe [tag]
	need_servers
	tag=${3:-}
	sed -e "s#@BASE@#$BASE#g" -e "s#@SBASE@#$SBASE#g" -e "s#@WSBASE@#${WS_BASE:-}#g" "$HERE/$1.txt" > "$DIR/$1$tag.txt"
	t0=$(now_ns)
	timeout 60 "$2" --script "$DIR/$1$tag.txt" > "$DIR/$1$tag.out" 2> "$DIR/$1$tag.err"
	code=$?
	t1=$(now_ns)
	if [ $code -ne 0 ]; then
		bad "$1$tag: script exit code $code"
		sed -e "s#$BASE#@BASE@#g" "$DIR/$1$tag.out" | tail -20
		head -20 "$DIR/$1$tag.err"
	else
		good "$1$tag: $(tail -1 "$DIR/$1$tag.out") ($(( (t1 - t0) / 1000000 )) ms)"
	fi
}

cli stdio "$BIN/stdio" "$DV/stdio.in" "$DV/stdio.expected"
cli lines "$BIN/lines" "$DV/lines.in" "$DV/lines.expected"
# Empty input: the program still ends with exit 0 and prints nothing.
need_servers
BOINK_CHECK=1 timeout 30 "$BIN/lines" --boink-run < /dev/null > "$DIR/empty.out" 2> "$DIR/empty.err"
code=$?
if [ $code -ne 0 ] || [ -s "$DIR/empty.out" ]; then bad "lines with empty input: exit $code"; cat "$DIR/empty.err"; else good "lines --boink-run with empty input: exit 0, no output"; fi

# Tool mode: exit!(3) while other tasks run.
need_servers
t0=$(now_ns)
(sleep 0.3; cat "$DV/tool.in") | BOINK_CHECK=1 timeout 30 "$BIN/tool" --boink-run > "$DIR/tool.out" 2> "$DIR/tool.err"
code=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
if [ $code -ne 3 ]; then
	bad "tool: exit code $code, expected 3"
	grep -v '^tick$' "$DIR/tool.err" | head -20
elif ! cmp -s "$DIR/tool.out" "$DV/tool.expected"; then
	bad "tool: standard output differs"
	diff "$DV/tool.expected" "$DIR/tool.out"
elif ! grep -qx 'task failed \[fails\]: Oops("on purpose")' "$DIR/tool.err" || ! grep -qx tick "$DIR/tool.err"; then
	bad "tool: standard error lacks the task error line or the ticks"
	head -20 "$DIR/tool.err"
elif [ $ms -gt 2500 ]; then
	bad "tool: took $ms ms"
else
	good "tool --boink-run: exit 3 with 3 tasks running, output equals the golden, $(grep -cx tick "$DIR/tool.err") ticks, $ms ms"
	grep '^\[host\] exit check' "$DIR/tool.err" | sed 's/^/[real]   /'
fi

# Files, processes, timers, desktop, Io.restrict, max_bytes.
need_servers
mkdir -p "$DIR/fsprobe-work" "$DIR/bin"
printf '#!/bin/sh\necho "$@" >> "%s/launched.txt"\n' "$DIR" > "$DIR/bin/xdg-open"
# (The golden is the DVUI suite's; both hosts pass notify-send a `--` (OP2, OP2d).)
# A notification with the title "fail" is one that the tool cannot show.
printf '#!/bin/sh\n[ "$2" = fail ] && exit 1\necho "$@" >> "%s/launched.txt"\n' "$DIR" > "$DIR/bin/notify-send"
chmod +x "$DIR/bin/xdg-open" "$DIR/bin/notify-send"
t0=$(now_ns)
PATH="$DIR/bin:$PATH" XDG_DATA_HOME="$DIR/xdg-data" BOINK_APP_NAME=fsprobe BOINK_CHOOSER=/picked/file.txt BOINK_CHECK=1 \
	timeout 60 "$BIN/fsprobe" --boink-run "$DIR/fsprobe-work" "$BASE" > "$DIR/fsprobe.out" 2> "$DIR/fsprobe.err"
code=$?
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
if [ $code -ne 0 ]; then
	bad "fsprobe: exit code $code"
	cat "$DIR/fsprobe.out" "$DIR/fsprobe.err" | head -40
elif ! cmp -s "$DIR/fsprobe.out" "$DV/fsprobe.expected"; then
	bad "fsprobe: standard output differs"
	diff "$DV/fsprobe.expected" "$DIR/fsprobe.out"
else
	good "fsprobe --boink-run: output equals the golden, exit 0, $ms ms"
	grep '^\[host\] exit check' "$DIR/fsprobe.err" | sed 's/^/[real]   /'
fi

# Open and notify (OP2): a text of the app is one argument of the tool, never an option and
# never read by a shell. The fake programs write one line a call: each argument in <>.
# xdg-open takes no `--`: a target with a leading `-` starts nothing. notify-send takes it.
mkdir -p "$DIR/open-bin"
for t in xdg-open notify-send; do
	printf '#!/bin/sh\n{ printf "%s"; for a; do printf " <%%s>" "$a"; done; echo; } >> "%s/opened.txt"\n' "$t" "$DIR" > "$DIR/open-bin/$t"
	chmod +x "$DIR/open-bin/$t"
done
PATH="$DIR/open-bin:$PATH" BOINK_CHECK=1 timeout 30 "$BIN/openprobe" --boink-run > "$DIR/openprobe.out" 2> "$DIR/openprobe.err"
code=$?
no='failed: a target with a leading - is not opened (xdg-open reads it as an option)'
cat > "$DIR/openprobe.want" <<'EOF'
open <https://a.example/?q=b c&d;$(touch x)`touch y`|z> ok
open <./-x> ok
open < -x> ok
EOF
for t in --version -- - -x; do echo "open <$t> $no" >> "$DIR/openprobe.want"; done
cat >> "$DIR/openprobe.want" <<'EOF'
notify <Saved> <notes.txt> ok
notify <--help> <-b> ok
notify <-t> <5> ok
notify <--> <--> ok
notify <a; touch x> <$(touch y)> ok
EOF
cat > "$DIR/opened.want" <<'EOF'
xdg-open <https://a.example/?q=b c&d;$(touch x)`touch y`|z>
xdg-open <./-x>
xdg-open < -x>
notify-send <--> <Saved> <notes.txt>
notify-send <--> <--help> <-b>
notify-send <--> <-t> <5>
notify-send <--> <--> <-->
notify-send <--> <a; touch x> <$(touch y)>
EOF
if [ $code -ne 0 ]; then
	bad "openprobe: exit code $code"
	head -20 "$DIR/openprobe.err"
elif ! cmp -s "$DIR/openprobe.out" "$DIR/openprobe.want"; then
	bad "openprobe: standard output differs"
	diff "$DIR/openprobe.want" "$DIR/openprobe.out"
elif ! cmp -s "$DIR/opened.txt" "$DIR/opened.want"; then
	bad "openprobe: the tools' arguments differ"
	diff "$DIR/opened.want" "$DIR/opened.txt"
else
	good "openprobe --boink-run: 12 texts, each one argument: 4 targets with a leading - refused, notify-send after --, no shell"
fi

# A link with no window (DF5): the release host in the harness opens nothing, also for a
# scheme that opens, and says so.
printf 'click "#http"\nclick "#file"\n' > "$DIR/links.txt"
rm -f "$DIR/opened.txt"
PATH="$DIR/open-bin:$PATH" timeout 30 "$BIN/links" --boink-ui "$DIR/links.txt" > "$DIR/links.out" 2> "$DIR/links.err"
code=$?
if [ $code -ne 0 ]; then
	bad "links --boink-ui: exit code $code"
	head -20 "$DIR/links.out" "$DIR/links.err"
elif [ -e "$DIR/opened.txt" ] || [ "$(grep 'link not opened' "$DIR/links.err")" != "[host] link not opened: http://a.example/p?q=1#f (no window)
[host] link not opened: file:///etc/hostname (only http, https and mailto links open)" ]; then
	bad "links --boink-ui: a link with no window: $(cat "$DIR/opened.txt" "$DIR/links.err" 2>/dev/null)"
else
	good "links --boink-ui: no window, nothing opened, one log line a click"
fi

# What open and notify start is on its own (OP3, tests/blitz/opener): the answers, a view left,
# the next of on_click_latest, a quit, 64 at once. Only the fakes are on the app's PATH.
if python3 -I -B "$HERE/../opener/check.py" real "$BIN/opener" > "$DIR/opener.out" 2>&1; then
	good "$(sed 's/^\[opener\] /opener: /' "$DIR/opener.out")"
else
	bad "opener:"
	head -40 "$DIR/opener.out"
fi

# The store (ST1c): a first start writes the local area to <data dir>/boink-storage.json
# (escapes, a removed key) and saves through the save chooser; a second start reads the key
# back with no session key, a `Codec.msgpack` key (bytes: base64 text in the file) is stored and its
# reply comes after the file is written; a bad file is kept as `.bad` and the area starts empty.
SD=$DIR/store-data
store_run() { # MODE: the output in $DIR/store-MODE.out, BOINK_CHECK's exit check
	XDG_DATA_HOME="$SD" BOINK_APP_NAME=storeprobe BOINK_CHOOSER="$DIR/saved.txt" BOINK_CHECK=1 \
		timeout 30 "$BIN/storeprobe" --boink-run "$1" > "$DIR/store-$1.out" 2> "$DIR/store-$1.err"
}
store_want() { # MODE TEXT...: the output's lines
	m=$1
	shift
	if ! printf '%s\n' "$@" | cmp -s - "$DIR/store-$m.out"; then
		bad "storeprobe $m: the output differs"
		printf '%s\n' "$@" | diff - "$DIR/store-$m.out"
		head -20 "$DIR/store-$m.err"
		return 1
	fi
}
if ! store_run write; then
	bad "storeprobe write: a nonzero exit"
	cat "$DIR/store-write.out" "$DIR/store-write.err" | head -20
elif store_want write "save saved" "bin kept, flushed yes" "bin 5" 'k v "quoted"' "line 2" "s 1" "keys=bin,k"; then
	got=$(cat "$SD/storeprobe/boink-storage.json" 2>/dev/null)
	if [ "$got" != '{"bin":"BQ==","k":"v \"quoted\"\nline 2"}' ]; then
		bad "storeprobe write: boink-storage.json holds: $got"
	elif [ "$(cat "$DIR/saved.txt" 2>/dev/null)" != "saved bytes" ]; then
		bad "storeprobe write: the save chooser's file holds: $(cat "$DIR/saved.txt" 2>/dev/null)"
	elif ! store_run read; then
		bad "storeprobe read: a nonzero exit"
		cat "$DIR/store-read.out" "$DIR/store-read.err" | head -20
	elif store_want read "bin 5" 'k v "quoted"' "line 2" "s missing" "keys=bin,k"; then
		printf '{"k": 1}' > "$SD/storeprobe/boink-storage.json"
		if ! store_run bad; then
			bad "storeprobe on a bad file: a nonzero exit"
		elif store_want bad "bin missing" "k missing" "s missing" "keys="; then
			if [ "$(cat "$SD/storeprobe/boink-storage.json.bad" 2>/dev/null)" != '{"k": 1}' ] || ! grep -q 'kept as' "$DIR/store-bad.err"; then
				bad "storeprobe on a bad file: no boink-storage.json.bad with its bytes, or no log line"
			else
				good "storeprobe --boink-run: the store kept across two starts in boink-storage.json, the session area not, a save through the chooser, a bad file kept as .bad"
			fi
		fi
	fi
fi

# Two processes, one storage file (ST9): process A (storewatch-a.txt) takes the changes that the
# short processes B1 to B3 (storewatch-b.txt) write to <data dir>/boink-storage.json through the
# `storage` subscription of `View.persist`: a value of the same size (v1 to v2), a value after A's own
# removal, a removal. A's own writes (a set, a removal) fire nothing: its note stays empty.
# Every wait is bounded: A's script has a time limit per step and the process 60 s; B's 20 s;
# a sync waits at most 10 s for a line of A's output.
WD=$DIR/watch-data
mkdir -p "$WD/storewatch"
printf '{"shared":"v1"}' > "$WD/storewatch/boink-storage.json"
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
	XDG_DATA_HOME="$WD" BOINK_APP_NAME=storewatch timeout 20 "$BIN/storewatch" --script "$DIR/watch-b-$2.txt" > "$DIR/watch-b-$2.out" 2> "$DIR/watch-b-$2.err" || { bad "storewatch: process B ($2) failed"; cat "$DIR/watch-b-$2.out"; return 1; }
}
XDG_DATA_HOME="$WD" BOINK_APP_NAME=storewatch timeout 60 "$BIN/storewatch" --script "$HERE/storewatch-a.txt" > "$DIR/watch-a.out" 2> "$DIR/watch-a.err" &
A_PID=$!
PIDS="$PIDS $A_PID"
if watch_b v1 set-v2 5 && watch_b none set-v3 12 && watch_b v3 forget 14; then
	if wait "$A_PID"; then
		good "storewatch: a second process's write (same size), a write after our removal and a removal reached the first through the storage subscription; its own set and removal fired nothing ($(tail -1 "$DIR/watch-a.out"))"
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

aborted; a0=$ABORTED
script dashboard "$BIN/dashboard"
expect_aborts dashboard "$a0" 3
script search "$BIN/search"
aborted; a0=$ABORTED
script uploads "$BIN/uploads"
expect_aborts uploads "$a0" 1
aborted; a0=$ABORTED
script checks "$BIN/checks"
expect_aborts checks "$a0" 1
script signup "$BIN/signup"

# The harness (a real Blitz document, typed keys) against the same server.
need_servers
sed -e "s#@BASE@#$BASE#g" "$HERE/search-ui.txt" > "$DIR/search-ui.txt"
timeout 60 "$BIN/search" --boink-check --boink-ui "$DIR/search-ui.txt" > "$DIR/search-ui.out" 2> "$DIR/search-ui.err"
code=$?
if [ $code -ne 0 ]; then
	bad "search-ui: exit code $code"
	grep -B2 -A3 FAIL "$DIR/search-ui.out" | head -20
	tail -5 "$DIR/search-ui.err"
else
	good "search-ui (--boink-ui): $(grep -c '^> ' "$DIR/search-ui.out") steps, $(tail -1 "$DIR/search-ui.out" | sed 's/^> //')"
fi

# The Close codes the server received, sorted (it records them after the closing handshake).
wsstats() { # base
	python3 -I -c 'import sys, urllib.request, ssl; c = ssl.create_default_context(cafile=sys.argv[2]); print("".join(sorted(urllib.request.urlopen(sys.argv[1] + "/wsstats", timeout=5, context=c if sys.argv[1].startswith("https") else None).read().decode().splitlines(True))), end="")' "$1" "$DIR/ca.pem"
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
	if [ $tls = plain ]; then WS_BASE=$WSBASE; else WS_BASE=$WSSBASE; fi
	script chat "$BIN/chat" "-$tls"
	script ticker "$BIN/ticker" "-$tls"
	need_servers
	t0=$(now_ns)
	wsurl=$(echo "$WS_BASE" | sed -e 's#^http:#ws:#' -e 's#^https:#wss:#')
	BOINK_CHECK=1 timeout 60 "$BIN/wsprobe" --boink-run "$wsurl" > "$DIR/wsprobe-$tls.out" 2> "$DIR/wsprobe-$tls.err"
	code=$?
	t1=$(now_ns)
	if [ $code -ne 0 ]; then
		bad "wsprobe ($tls): exit code $code"
		cat "$DIR/wsprobe-$tls.out" "$DIR/wsprobe-$tls.err" | head -30
	elif ! cmp -s "$DIR/wsprobe-$tls.out" "$DV/wsprobe.expected"; then
		bad "wsprobe ($tls): standard output differs"
		diff "$DV/wsprobe.expected" "$DIR/wsprobe-$tls.out"
	else
		good "wsprobe --boink-run ($tls): output equals the golden, exit 0, $(( (t1 - t0) / 1000000 )) ms"
		grep '^\[host\] exit check' "$DIR/wsprobe-$tls.err" | sed 's/^/[real]   /'
	fi
	sleep 0.3
	need_servers
	got=$(wsstats "$WS_BASE")
	if [ "$got" != "$WANT_CLOSES" ]; then
		bad "ws ($tls): the server saw these Close codes:"
		echo "$got"
	else
		good "ws ($tls): the server saw 1001 from every socket whose scope ended (kraken off, wsprobe's two scopes, 5 at the exits), wsprobe's 1000, none from the sockets it closed"
	fi
done

if [ $fails -ne 0 ]; then
	echo "[real] $passes passed, $fails failed"
	exit 1
fi
echo "[real] all $passes checks passed"
exit 0
