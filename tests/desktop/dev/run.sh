#!/usr/bin/env bash
# The loop of `boink dev --host=desktop app.roc` (docs/TEMPLATES_DESIGN.md 12.1, D3), imitated, so
# the desktop host's half of dev mode (platforms/desktop/host/src/dev.rs) can be tested
# before boink has its half (docs/gpu/blitz-design.md 12, "Sets and dev mode").
#
#   tests/desktop/dev/run.sh [--max-builds N] [--max-seconds S] [--quit-file] [--keep-stage DIR] APP.roc [APP ARGS...]
#   tests/desktop/dev/run.sh --selftest [--window]
#   tests/desktop/dev/run.sh --selftest-keep [--quit-file]
#   tests/desktop/dev/run.sh --selftest-keep-tpl
#
# The loop: build APP (scripts/desktop.sh build: boink for a template directory, the `ops`
# flavor when the app exposes `ops`). A failed build writes its report, without colours,
# to <app dir>/.boink/<app>/dev-error and the running app (the last good build) stays. A
# good build empties dev-error, sends SIGTERM to the running app, waits at most 5 s (then
# SIGKILL), and starts the new executable (a copy, so the next build does not touch it)
# with BOINK_DEV_STATE=<app dir>/.boink/<app>/dev-state. Then it polls the app directory's
# files (not subdirectories) every 0.5 s and builds again after a change. It ends at the
# first change after N builds (default 1000) or after S seconds (default 3600), SIGTERMs
# the app and waits for it. --quit-file: a restart ends the running app with the quit file
# (dev-state.quit next to the state file, what `boink dev` does on Windows, which has no
# SIGTERM) in place of SIGTERM; the host writes its state and deletes the file; 5 s, then
# SIGKILL. The end of the loop still sends SIGTERM.
# --keep-stage DIR: the staging of `boink build --dev-keep` imitated (boink chooses only web
# keep flavors today): before each build, the app directory's files are copied to DIR (a
# sibling of the app directory, so the header's relative paths hold) and the app gets
# `keep` from tests/desktop/dev/keep_stage.zig (boink's keep.zig); DIR's app is built (the
# `ops_keep` flavor). The state stays in <app dir>/.boink/<app>/.
# The app's output goes to <app dir>/.boink/<app>/app.log, the loop's lines to stdout.
#
# --selftest: the loop on a copy of examples/desktop/windows.roc in .tmp/desktop/dev-loop/,
# headless (the app runs a harness script that waits; its window sizes are its documents')
# or with --window in real windows (needs a display). It breaks the app (a build error: the
# overlay is shown in the running app), fixes it (a good build: the old app writes its
# state on SIGTERM and exits 0, the new one restores the windows and removes the overlay).
# With --window the restart uses the quit file (--quit-file) and the end SIGTERM, so a real
# window takes both.
# --selftest-keep: dev mode level 3 through the loop (see `selftest_keep`).
# --selftest-keep-tpl: the same on the template TodoMVC with --keep-stage (`selftest_keep_tpl`).
# Exit 0 when every check holds, 77 when --window has no display.
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"

log() { echo "[dev] $*"; }

loop() {
	local max_builds=1000 max_seconds=3600 quit_file=0 stage="" tool=$ROOT/.tmp/desktop/dev-keep-tool/keep_stage
	while [ $# -gt 0 ]; do
		case $1 in
		--max-builds) max_builds=$2; shift 2 ;;
		--max-seconds) max_seconds=$2; shift 2 ;;
		--quit-file) quit_file=1; shift ;;
		--keep-stage) stage=$2; shift 2 ;;
		*) break ;;
		esac
	done
	[ $# -ge 1 ] || { echo "usage: $0 [--max-builds N] [--max-seconds S] APP.roc [APP ARGS...]" >&2; return 2; }
	local src=$1 dir name sdir state err pid="" builds=0 n=0 stamp="" now start
	shift
	dir=$(cd "$(dirname "$src")" && pwd)
	name=$(basename "$src" .roc)
	sdir=$dir/.boink/$name
	state=$sdir/dev-state
	err=$sdir/dev-error
	mkdir -p "$sdir"
	if [ -n "$stage" ]; then
		mkdir -p "$stage" "$(dirname "$tool")"
		tools/zig/zig build-exe -OReleaseSafe --dep keep -Mroot=tests/desktop/dev/keep_stage.zig -Mkeep=zig/boink/src/keep.zig -femit-bin="$tool" \
			--cache-dir "$ROOT/.tmp/desktop/zig-cache" --global-cache-dir "$ROOT/.tmp/desktop/zig-global-cache" || return 1
	fi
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
			local out exe bsrc=$src
			if [ -n "$stage" ]; then
				# boink's staged copy: the directory's files, the app with `keep` added.
				find "$dir" -maxdepth 1 -type f ! -name "$name.roc" -exec cp -p {} "$stage/" \;
				bsrc=$stage/$name.roc
				log "staged: keep $("$tool" "$src" "$bsrc")"
			fi
			if out=$(scripts/desktop.sh build "$bsrc" 2> "$sdir/build.log") && exe=$(printf '%s\n' "$out" | tail -1) && [ -x "$exe" ]; then
				n=$((n + 1))
				cp "$exe" "$sdir/app.$n"
				: > "$err"
				if [ $quit_file = 1 ]; then stop_app file; else stop_app; fi
				log "start build $n"
				BOINK_DEV_STATE=$state "$sdir/app.$n" "$@" >> "$sdir/app.log" 2>&1 &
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
	sdir=$w/app/.boink/windows
	looplog=$w/loop.log
	local args=(prefs)
	if [ $window = 0 ]; then
		printf '%s\n' 'args "prefs"' 'size 500 400' 'wait 60000' > "$w/keepalive.txt"
		args=(--boink-check --boink-ui "$w/keepalive.txt")
	else
		args=(prefs --boink-check)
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

# --selftest-keep [--quit-file]: dev mode level 3 through the loop, headless, on a copy of
# examples/desktop/todos.roc (its `keep`: the derived JSON codec) in .tmp/desktop/dev-keep-loop/.
# The app runs the harness script keepalive.txt, which the test rewrites before each edit
# (it is outside the app directory, so it starts no build). Build 1 types 3 todos and
# sizes the window to 500x400. Edit 1, a class in the view: build 2 has the 3 todos (the
# model kept over the rebuild: `init!` gives none) and the window at 500x400. Edit 2, Model
# renames `draft` to `entry`: build 3 starts fresh (no todos), stderr says `model not
# kept`, and the notice shows. Each app ends on SIGTERM (or the quit file) with exit 0, so
# every expectation of its script held.
selftest_keep() {
	local qf=() fails=0
	[ "${1:-}" = --quit-file ] && qf=(--quit-file)
	local w=$ROOT/.tmp/desktop/dev-keep-loop app sdir looplog ka
	rm -rf "$w"
	mkdir -p "$w/app"
	app=$w/app/todos.roc
	sed -e 's#"\.\./\.\./#"../../../../#g' examples/desktop/todos.roc > "$app"
	cp examples/desktop/tw.css "$w/app/"
	sdir=$w/app/.boink/todos
	looplog=$w/loop.log
	ka=$w/keepalive.txt
	printf '%s\n' 'expect count "#list > div" 0' 'type #new "milk"' 'key Enter' 'type #new "eggs"' 'key Enter' \
		'type #new "bread"' 'key Enter' 'expect count "#list > div" 3' 'size 500 400' 'expect law' 'wait 60000' > "$ka"
	loop --max-builds 3 --max-seconds 300 ${qf[@]+"${qf[@]}"} "$app" --boink-check --boink-ui "$ka" > "$looplog" 2>&1 &
	local lp=$!
	# The harness prints a step's line after the step: `> expect law` is out when the wait starts.
	wait_for "$sdir/app.log" 120 '^> expect law' || fails=$((fails + 1))
	# Edit 1: a class in the view; the next app finds the model.
	printf '%s\n' 'expect count "#list > div" 3' 'expect text #left "3 left"' 'expect text "#list > div:nth-child(3) span" "bread"' \
		'expect count #boink-dev-notice 0' 'expect law' 'wait 60000' > "$ka"
	sed -i 's/^column = "flex flex-col h-screen p-4 gap-2/column = "flex flex-col h-screen p-3 gap-2/' "$app"
	grep -q 'h-screen p-3' "$app" || { echo "[dev] FAIL: the class edit was not made"; fails=$((fails + 1)); }
	wait_for "$looplog" 120 'start build 2' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 30 '\[host\] dev: model kept \([0-9]+ bytes\)' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 10 'dev: window main restored at 500x400' || fails=$((fails + 1))
	local t=0
	while [ "$(grep -c '^> expect law' "$sdir/app.log")" -lt 2 ] && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	[ "$(grep -c '^> expect law' "$sdir/app.log")" = 2 ] || { echo "[dev] FAIL: build 2 did not reach its wait"; fails=$((fails + 1)); }
	# Edit 2: Model renames a field; the saved text cannot be read: a fresh start.
	printf '%s\n' 'expect count "#list > div" 0' 'expect count #boink-dev-notice 1' 'expect law' 'wait 60000' > "$ka"
	sed -i 's/draft/entry/g' "$app"
	wait_for "$looplog" 120 'start build 3' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 30 '\[host\] dev: model not kept: .*entry' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 10 'dev: notice shown' || fails=$((fails + 1))
	t=0
	while [ "$(grep -c '^> expect law' "$sdir/app.log")" -lt 3 ] && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	[ "$(grep -c '^> expect law' "$sdir/app.log")" = 3 ] || { echo "[dev] FAIL: build 3 did not reach its wait"; fails=$((fails + 1)); }
	# The next change ends the loop (--max-builds 3), which ends the app.
	touch "$app"
	wait "$lp"
	grep -c 'ended (exit 0)' "$looplog" | grep -qx 3 || { echo "[dev] FAIL: not every app ended with exit 0 (a failed expectation, or the state not written)"; fails=$((fails + 1)); }
	grep -q '^FAIL\|^\[host\] FAIL' "$sdir/app.log" && { echo "[dev] FAIL: the app's log has FAIL lines:"; grep -A2 'FAIL' "$sdir/app.log" | head -20; fails=$((fails + 1)); }
	if [ ${#qf[@]} -gt 0 ]; then
		[ "$(grep -c 'ended on the quit file and deleted it' "$looplog")" = 2 ] || { echo "[dev] FAIL: the restarts did not end on the quit file"; fails=$((fails + 1)); }
	fi
	echo "[dev] the loop:"
	sed 's/^/[dev]   /' "$looplog"
	echo "[dev] the app's lines:"
	grep '\[host\] dev:' "$sdir/app.log" | sed 's/^/[dev]   /'
	if [ $fails -eq 0 ]; then
		echo "[dev] selftest-keep ($([ ${#qf[@]} -gt 0 ] && echo 'quit file' || echo SIGTERM)): pass: 3 todos kept over a class edit, the window at 500x400; a field rename starts fresh ($(grep -m1 -o 'model not kept: .*' "$sdir/app.log"))"
	else
		echo "[dev] selftest-keep: $fails failed (logs in $w)"
	fi
	[ $fails -eq 0 ]
}

# --selftest-keep-tpl: D4e on the desktop, headless: the template TodoMVC (a copy of
# examples/desktop/todomvc_tpl, which has no `keep`) through the loop with --keep-stage,
# in .tmp/desktop/dev-keep-tpl/ (app/ is the user's directory, stage/ boink's copy). Build
# 1 types 3 todos and sizes the window to 500x400. Edit 1, a handler in TodoMvc.boink (the
# destroy button completes its todo): build 2 has the 3 todos and the window at 500x400,
# and the new handler runs. Edit 2, the model type (`next_id` renamed): build 3 starts
# fresh, stderr says `model not kept`, and the notice shows. The user's app.roc never gets
# `keep`. Each app ends on SIGTERM with exit 0, so every expectation of its script held.
# Later `boink dev --host=desktop` takes the place of the loop and --keep-stage.
selftest_keep_tpl() {
	local fails=0 w=$ROOT/.tmp/desktop/dev-keep-tpl app tpl sdir looplog ka
	rm -rf "$w"
	mkdir -p "$w/app" "$w/stage"
	app=$w/app/app.roc
	tpl=$w/app/TodoMvc.boink
	sed -e 's#"\.\./\.\./\.\./#"../../../../#g' examples/desktop/todomvc_tpl/app.roc > "$app"
	cp examples/desktop/todomvc_tpl/TodoMvc.boink "$tpl"
	grep -q '^app \[Model, init!, ops, view\]' "$app" || { echo "[dev] FAIL: examples/desktop/todomvc_tpl/app.roc changed (header)"; return 1; }
	cp "$app" "$w/app.orig"
	sdir=$w/app/.boink/app
	looplog=$w/loop.log
	ka=$w/keepalive.txt
	printf '%s\n' 'expect count ".todo-list li" 0' 'type .new-todo "milk"' 'key Enter' 'type .new-todo "eggs"' 'key Enter' \
		'type .new-todo "bread"' 'key Enter' 'expect count ".todo-list li" 3' 'size 500 400' 'expect law' 'wait 60000' > "$ka"
	loop --max-builds 3 --max-seconds 400 --keep-stage "$w/stage" "$app" --boink-check --boink-ui "$ka" > "$looplog" 2>&1 &
	local lp=$!
	wait_for "$sdir/app.log" 180 '^> expect law' || fails=$((fails + 1))
	# Edit 1: a handler in the template; the next app finds the model and runs the new handler.
	printf '%s\n' 'expect count ".todo-list li" 3' 'expect text ".todo-list li:nth-child(3) label" "bread"' 'expect text .todo-count "3 items left"' \
		'expect count #boink-dev-notice 0' 'click ".destroy" @0' 'expect count ".todo-list li" 3' 'expect text .todo-count "2 items left"' \
		'expect law' 'wait 60000' > "$ka"
	sed -i 's#<button class="destroy" onclick={drop(todo)}>#<button class="destroy" onclick={todo = { ..todo, done: Bool.True }}>#' "$tpl"
	grep -q 'class="destroy" onclick={todo = ' "$tpl" || { echo "[dev] FAIL: the handler edit was not made (TodoMvc.boink changed)"; fails=$((fails + 1)); }
	wait_for "$looplog" 180 'start build 2' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 30 '\[host\] dev: model kept \([0-9]+ bytes\)' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 10 'dev: window main restored at 500x400' || fails=$((fails + 1))
	local t=0
	while [ "$(grep -c '^> expect law' "$sdir/app.log")" -lt 2 ] && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	[ "$(grep -c '^> expect law' "$sdir/app.log")" = 2 ] || { echo "[dev] FAIL: build 2 did not reach its wait"; fails=$((fails + 1)); }
	# Edit 2: the model type changes; the saved text cannot be read: a fresh start.
	printf '%s\n' 'expect count ".todo-list li" 0' 'expect count #boink-dev-notice 1' 'expect law' 'wait 60000' > "$ka"
	sed -i 's/next_id/next_n/g' "$tpl"
	wait_for "$looplog" 180 'start build 3' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 30 '\[host\] dev: model not kept: ' || fails=$((fails + 1))
	wait_for "$sdir/app.log" 10 'dev: notice shown' || fails=$((fails + 1))
	t=0
	while [ "$(grep -c '^> expect law' "$sdir/app.log")" -lt 3 ] && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	[ "$(grep -c '^> expect law' "$sdir/app.log")" = 3 ] || { echo "[dev] FAIL: build 3 did not reach its wait"; fails=$((fails + 1)); }
	# The next change ends the loop (--max-builds 3), which ends the app.
	touch "$tpl"
	wait "$lp"
	grep -c 'ended (exit 0)' "$looplog" | grep -qx 3 || { echo "[dev] FAIL: not every app ended with exit 0 (a failed expectation, or the state not written)"; fails=$((fails + 1)); }
	[ "$(grep -c 'staged: keep added' "$looplog")" = 3 ] || { echo "[dev] FAIL: the staged copy did not get keep for each build"; fails=$((fails + 1)); }
	cmp -s "$app" "$w/app.orig" || { echo "[dev] FAIL: the user's app.roc changed"; fails=$((fails + 1)); }
	grep -q '^FAIL\|^\[host\] FAIL' "$sdir/app.log" && { echo "[dev] FAIL: the app's log has FAIL lines:"; grep -A2 'FAIL' "$sdir/app.log" | head -20; fails=$((fails + 1)); }
	echo "[dev] the loop:"
	sed 's/^/[dev]   /' "$looplog"
	echo "[dev] the app's lines:"
	grep '\[host\] dev:' "$sdir/app.log" | sed 's/^/[dev]   /'
	if [ $fails -eq 0 ]; then
		echo "[dev] selftest-keep-tpl: pass: template TodoMVC (keep added by the staging) kept 3 todos over a handler edit in TodoMvc.boink, the window at 500x400; a model type change starts fresh ($(grep -m1 -o 'model not kept: .*' "$sdir/app.log" | cut -c1-80))"
	else
		echo "[dev] selftest-keep-tpl: $fails failed (logs in $w)"
	fi
	[ $fails -eq 0 ]
}

case ${1:-} in
--selftest) shift; selftest "$@" ;;
--selftest-keep) shift; selftest_keep "$@" ;;
--selftest-keep-tpl) shift; selftest_keep_tpl "$@" ;;
*) loop "$@" ;;
esac
