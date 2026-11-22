#!/usr/bin/env bash
# The loop of `shpc dev --host=desktop app.roc` (docs/SHPC_DESIGN.md 12.1, D3), imitated, so
# the desktop host's half of dev mode (platforms/desktop/host/src/dev.rs) can be tested
# before shpc has its half (docs/gpu/blitz-design.md 12, "Sets and dev mode").
#
#   tests/desktop/dev/run.sh [--max-builds N] [--max-seconds S] [--quit-file] APP.roc [APP ARGS...]
#   tests/desktop/dev/run.sh --selftest [--window]
#
# The loop: build APP (scripts/desktop.sh build: shpc for a template directory, the `ops`
# flavor when the app exposes `ops`). A failed build writes its report, without colours,
# to <app dir>/.shpc/<app>/dev-error and the running app (the last good build) stays. A
# good build empties dev-error, sends SIGTERM to the running app, waits at most 5 s (then
# SIGKILL), and starts the new executable (a copy, so the next build does not touch it)
# with SHP_DEV_STATE=<app dir>/.shpc/<app>/dev-state. Then it polls the app directory's
# files (not subdirectories) every 0.5 s and builds again after a change. It ends at the
# first change after N builds (default 1000) or after S seconds (default 3600), SIGTERMs
# the app and waits for it. --quit-file: a restart ends the running app with the quit file
# (dev-state.quit next to the state file, what `shpc dev` does on Windows, which has no
# SIGTERM) in place of SIGTERM; the host writes its state and deletes the file; 5 s, then
# SIGKILL. The end of the loop still sends SIGTERM.
# The app's output goes to <app dir>/.shpc/<app>/app.log, the loop's lines to stdout.
#
# --selftest: the loop on a copy of examples/desktop/windows.roc in .tmp/desktop/dev-loop/,
# headless (the app runs a harness script that waits; its window sizes are its documents')
# or with --window in real windows (needs a display). It breaks the app (a build error: the
# overlay is shown in the running app), fixes it (a good build: the old app writes its
# state on SIGTERM and exits 0, the new one restores the windows and removes the overlay).
# With --window the restart uses the quit file (--quit-file) and the end SIGTERM, so a real
# window takes both.
# Exit 0 when every check holds, 77 when --window has no display.
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"

log() { echo "[dev] $*"; }

loop() {
	local max_builds=1000 max_seconds=3600 quit_file=0
	while [ $# -gt 0 ]; do
		case $1 in
		--max-builds) max_builds=$2; shift 2 ;;
		--max-seconds) max_seconds=$2; shift 2 ;;
		--quit-file) quit_file=1; shift ;;
		*) break ;;
		esac
	done
	[ $# -ge 1 ] || { echo "usage: $0 [--max-builds N] [--max-seconds S] APP.roc [APP ARGS...]" >&2; return 2; }
	local src=$1 dir name sdir state err pid="" builds=0 n=0 stamp="" now start
	shift
	dir=$(cd "$(dirname "$src")" && pwd)
	name=$(basename "$src" .roc)
	sdir=$dir/.shpc/$name
	state=$sdir/dev-state
	err=$sdir/dev-error
	mkdir -p "$sdir"
	start=$(date +%s)
	stop_app() { # [file]: end the app with the quit file, else SIGTERM
		[ -n "$pid" ] || return 0
		if kill -0 "$pid" 2> /dev/null; then
			local how=SIGTERM
			if [ "${1:-}" = file ]; then
				how="the quit file"
				: > "$state.quit"
			else
				kill -TERM "$pid" 2> /dev/null
			fi
			local t=0
			while kill -0 "$pid" 2> /dev/null && [ $t -lt 50 ]; do sleep 0.1; t=$((t + 1)); done
			if kill -0 "$pid" 2> /dev/null; then
				log "the app did not end within 5 s of $how: SIGKILL"
				kill -KILL "$pid" 2> /dev/null
			fi
			if [ "$how" != SIGTERM ]; then
				if [ -e "$state.quit" ]; then log "the quit file is still there after the app ended"; rm -f "$state.quit"; else log "the app ended on the quit file and deleted it"; fi
			fi
		fi
		local code=0
		wait "$pid" 2> /dev/null || code=$?
		log "app $pid ended (exit $code)"
		pid=""
	}
	trap 'stop_app; exit 0' INT TERM
	while :; do
		now=$(ls -l --time-style=+%s.%N "$dir"/* 2> /dev/null | md5sum | cut -c1-32)
		if [ "$now" != "$stamp" ]; then
			stamp=$now
			# The change after the last allowed build ends the loop.
			[ "$builds" -ge "$max_builds" ] && break
			builds=$((builds + 1))
			log "build $builds of $src"
			local out exe
			if out=$(scripts/desktop.sh build "$src" 2> "$sdir/build.log") && exe=$(printf '%s\n' "$out" | tail -1) && [ -x "$exe" ]; then
				n=$((n + 1))
				cp "$exe" "$sdir/app.$n"
				: > "$err"
				if [ $quit_file = 1 ]; then stop_app file; else stop_app; fi
				log "start build $n"
				SHP_DEV_STATE=$state "$sdir/app.$n" "$@" >> "$sdir/app.log" 2>&1 &
				pid=$!
				rm -f "$sdir/app.$((n - 1))"
			else
				sed 's/\x1b\[[0-9;]*m//g' "$sdir/build.log" > "$err.tmp"
				mv "$err.tmp" "$err"
				log "build failed: the report is in $err ($(wc -l < "$err" | tr -d ' ') lines); the last good build keeps running"
			fi
			# A build may take long; changes made during it are seen next time.
			stamp=$(ls -l --time-style=+%s.%N "$dir"/* 2> /dev/null | md5sum | cut -c1-32)
		fi
		[ $(($(date +%s) - start)) -ge "$max_seconds" ] && break
		sleep 0.5
	done
	stop_app
	log "end after $builds builds"
}

# Wait at most $2 s until file $1 has a line matching $3.
wait_for() {
	local t=0
	while [ $t -lt $(($2 * 10)) ]; do
		grep -qE "$3" "$1" 2> /dev/null && return 0
		sleep 0.1
		t=$((t + 1))
	done
	echo "[dev] FAIL: no line matching '$3' in $1 after $2 s" >&2
	return 1
}

selftest() {
	local window=0 fails=0
	[ "${1:-}" = --window ] && window=1
	if [ $window = 1 ] && [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
		echo "[dev] skip: --window needs DISPLAY or WAYLAND_DISPLAY"
		return 77
	fi
	local w=$ROOT/.tmp/desktop/dev-loop app sdir looplog
	rm -rf "$w"
	mkdir -p "$w/app"
	app=$w/app/windows.roc
	# Four levels below the repository: the relative paths of the header get one more ../.
	sed -e 's#"\.\./\.\./#"../../../../#g' examples/desktop/windows.roc > "$app"
	sdir=$w/app/.shpc/windows
	looplog=$w/loop.log
	local args=(prefs)
	if [ $window = 0 ]; then
		printf '%s\n' 'args "prefs"' 'size 500 400' 'wait 60000' > "$w/keepalive.txt"
		args=(--shp-check --shp-ui "$w/keepalive.txt")
	else
		args=(prefs --shp-check)
	fi
	if [ $window = 1 ]; then
		# The first app opens its windows at these sizes (not the elements' 420x320 and
		# 300x200), and writes what the OS windows have on SIGTERM.
		mkdir -p "$sdir"
		printf '%s\n' 'window main_window - - 520 380' 'window prefs - - 330 210' > "$sdir/dev-state"
	fi
	local qf=()
	[ $window = 1 ] && qf=(--quit-file)
	loop --max-builds 3 --max-seconds 240 ${qf[@]+"${qf[@]}"} "$app" "${args[@]}" > "$looplog" 2>&1 &
	local lp=$!
	wait_for "$sdir/app.log" 120 '\[host\] dev: state' || fails=$((fails + 1))
	[ $window = 1 ] && { wait_for "$sdir/app.log" 30 'first frame' || fails=$((fails + 1)); }
	sleep 1
	# 1. A build error: the report goes to dev-error, the running app shows it.
	cp "$app" "$w/good.roc"
	printf '\nthis is not roc\n' >> "$app"
	wait_for "$looplog" 120 'build failed' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 10 'dev: error overlay shown' || fails=$((fails + 1))
	[ -s "$sdir/dev-error" ] || { echo "[dev] FAIL: dev-error is empty after a failed build"; fails=$((fails + 1)); }
	# 2. The fix: a good build; the old app writes its state and exits 0; the new one
	#    restores the windows; dev-error is empty, so no overlay.
	sed 's/^css = "body { margin: 0;/css = "body { margin: 0; padding: 0;/' "$w/good.roc" > "$app"
	wait_for "$looplog" 120 'start build 2' || fails=$((fails + 1))
	wait_for "$looplog" 10 'ended \(exit 0\)' || fails=$((fails + 1))
	if [ $window = 1 ]; then
		wait_for "$looplog" 10 'ended on the quit file and deleted it' || fails=$((fails + 1))
		wait_for "$sdir/app.log" 10 'dev: .*dev-state.quit appeared' || fails=$((fails + 1))
	fi
	wait_for "$sdir/app.log" 30 'dev: window main_window restored' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 10 'dev: window prefs restored' || fails=$((fails + 1))
	[ -s "$sdir/dev-error" ] && { echo "[dev] FAIL: dev-error is not empty after a good build"; fails=$((fails + 1)); }
	grep -q '^window main_window ' "$sdir/dev-state" || { echo "[dev] FAIL: no main_window record in dev-state"; fails=$((fails + 1)); }
	if [ $window = 0 ]; then
		grep -q '^window main_window - - 500 400$' "$sdir/dev-state" || { echo "[dev] FAIL: dev-state does not keep the 500x400 main window"; fails=$((fails + 1)); }
		grep -q 'dev: window main_window restored at 500x400' "$sdir/app.log" || { echo "[dev] FAIL: the main window did not come back at 500x400"; fails=$((fails + 1)); }
	else
		# The OS windows had the restored sizes (positions: `-` on Wayland, numbers on X11).
		grep -qE '^window main_window [-0-9.]+ [-0-9.]+ 520 380$' "$sdir/dev-state" || { echo "[dev] FAIL: the main window did not open at 520x380"; fails=$((fails + 1)); }
		grep -qE '^window prefs [-0-9.]+ [-0-9.]+ 330 210$' "$sdir/dev-state" || { echo "[dev] FAIL: the preferences window did not open at 330x210"; fails=$((fails + 1)); }
		grep -q 'dev: window main_window restored at 520x380' "$sdir/app.log" || { echo "[dev] FAIL: the second app did not restore 520x380"; fails=$((fails + 1)); }
	fi
	# 3. The next change ends the loop (--max-builds 3), which ends the app.
	cp "$w/good.roc" "$app"
	wait "$lp"
	grep -c 'ended (exit 0)' "$looplog" | grep -qx 2 || { echo "[dev] FAIL: not every app ended with exit 0 on SIGTERM (or the quit file)"; fails=$((fails + 1)); }
	echo "[dev] the loop:"
	sed 's/^/[dev]   /' "$looplog"
	echo "[dev] the app's lines:"
	grep '\[host\] dev:' "$sdir/app.log" | sed 's/^/[dev]   /'
	echo "[dev] dev-state:"
	sed 's/^/[dev]   /' "$sdir/dev-state"
	if [ $fails -eq 0 ]; then
		echo "[dev] selftest ($([ $window = 1 ] && echo window || echo headless)): pass"
	else
		echo "[dev] selftest: $fails failed (logs in $w)"
	fi
	[ $fails -eq 0 ]
}

case ${1:-} in
--selftest) shift; selftest "$@" ;;
*) loop "$@" ;;
esac
