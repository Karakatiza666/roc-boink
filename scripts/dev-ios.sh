#!/usr/bin/env bash
# `boink dev --host=ios` (docs/MOBILE_DEV_DESIGN.md 5). `linux`: the real loop on Linux with no
# Mac, a fake xcrun (tests/ios/fake_simctl.py, through XCRUN=) and a fake ios.sh
# (tests/ios/fake_ios.sh, IOS_SH=). A copy of examples/ios/counter in .tmp/dev-ios/app/ (three
# levels deep, as the example, so the header's paths hold) is built as boink builds it
# (arm64mac); the fake link marks it with `boink ios-retag` as ios.sh does, and makes the same app for x64glibc with
# the Linux test host, which the fake `simctl launch` runs. It polls the dev files of the fake
# data container, which moves at each `simctl install`.
#
#   scripts/dev-ios.sh linux <roc> <libhost.a>   (zig build dev-ios)
#   scripts/dev-ios.sh mac <roc>                 the Mac: the real xcrun, ios.sh and the booted
#                                                simulator (.github/workflows/ios.yml job dev);
#                                                the live app's probe presses + three times at
#                                                each start, so the counts show the kept model;
#                                                times in .tmp/dev-ios-mac/times.txt
#
# Linux:
#
# | Step | Edit                             | Want                                                        |
# |------|----------------------------------|-------------------------------------------------------------|
# | 1    | none: build 1, 3 clicks on +     | host libraries, link, install, launch; BOINK_DEV_BUILD=1    |
# | 2    | the Reset button's label         | no build; `dev-specs`; the app swaps; the count 3 stays     |
# | 3    | the + handler (+10)              | build 2; build 1 ends on the quit file, model saved; kept   |
# |      |                                  | across the moved container                                  |
# | 4    | the label again                  | `specs 2 2` against build 2's own spec; the app swaps       |
# | 5    | a compile error in the handler   | build 3 fails; `dev-error` on the app, which runs on        |
# | 6    | the handler fixed (+100)         | build 4; the model kept (33, then 333); no error any more   |
# | 6b   | a compile error, then undone     | build 5 fails; no build to undo; the error goes             |
# | 6c   | app.roc broken, then a label     | builds 6 and 7 fail; no swap; the error stays               |
# | 7    | app.roc as before                | boink ends (--max-builds=7), the app ends on the quit file  |
# | 8    | a launch that fails on a rebuild | the message; the loop goes on; the next build starts        |
# | 9    | Ctrl-C (SIGINT to the group)     | the app ends on the quit file, exit 0                       |
# | 10   | the app runs by hand; a session  | it ends on the quit file before the install, its model is   |
# |      | with URL_SCHEME, a silent app    | kept; `ios.sh link --scheme`; started with no output        |
# | 11   | a launch that fails at the start | the message, exit 1                                         |
#
# Mac: build 1; a markup edit; a handler edit; a compile error (the app says it shows the
# report); the fix (no report any more); Ctrl-C; then a session with the app already running
# by hand. Ctrl-C ends each session.
#
# The fake records a call boink must not make, a write in place and a state path of an old
# container. No line of the app's output keeps the CR of the pty. Exit 0 when every check holds.
# Run from anywhere, after `zig build boink` (BOINK: another boink).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-} roc=${2:-} host=${3:-}
{ [ "$mode" = linux ] && [ -n "$roc" ] && [ -f "$host" ]; } || { [ "$mode" = mac ] && [ -n "$roc" ]; } ||
	{ echo "usage: scripts/dev-ios.sh linux <roc> <libhost.a> | mac <roc>" >&2; exit 2; }
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
[ "$mode" = linux ] && host=$(cd "$(dirname "$host")" && pwd)/$(basename "$host")
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }
zig=${ZIG:-$root/tools/zig/zig}

w=$root/.tmp/dev-ios
[ "$mode" = mac ] && w=$root/.tmp/dev-ios-mac
app=$w/app/app.roc tpl=$w/app/Counter.boink log=$w/dev.log
sim=$w/sim
rm -rf "${w:?}"
mkdir -p "$w/app" "$sim"
cp examples/ios/counter/app.roc "$app"
cp examples/ios/counter/Counter.boink "$tpl"
pid= hand=
# The apps the fake started.
kill_apps() {
	[ -f "$sim/pids" ] && while read -r p; do kill -KILL "$p" 2>/dev/null; done <"$sim/pids"
}
cleanup() {
	[ -n "$pid" ] && kill "$pid" 2>/dev/null
	[ -n "$hand" ] && kill "$hand" 2>/dev/null
	if [ "$mode" = linux ]; then kill_apps; else xcrun simctl terminate booted dev.boink.host >/dev/null 2>&1; fi
}
trap cleanup EXIT
fails=0
bad() { echo "FAIL dev-ios: $1"; fails=$((fails + 1)); }
ok() { echo "PASS dev-ios: $1"; }
check() { # message command...
	local m=$1
	shift
	if "$@"; then ok "$m"; else bad "$m"; fi
}
# Wait at most $1 s for a line of the file $2 that matches $3. With boink gone there is nothing to wait for.
wait_for() {
	local t=0
	while [ $t -lt $(($1 * 10)) ]; do
		grep -qE -- "$3" "$2" 2>/dev/null && return 0
		# (no boink yet: the app by hand)
		[ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null && break
		sleep 0.1
		t=$((t + 1))
	done
	grep -qE -- "$3" "$2" 2>/dev/null
}
step() { # seconds file regex message
	if wait_for "$1" "$2" "$3"; then ok "$4"; else
		bad "$4 (no line matching '$3' in ${2#"$w"/} within $1 s)"
		# Each step builds on the one before it.
		finish
	fi
}
# What the fake simulator recorded; checked before each new simulator and at the end.
violations() {
	[ "$mode" = linux ] || return 0
	if [ -f "$sim/violations" ]; then bad "the fake simulator saw: $(sort -u "$sim/violations" | head -5)"; else ok "no unknown call, no write in place, no old container"; fi
}
new_sim() {
	violations
	kill_apps
	rm -rf "${sim:?}"
	mkdir -p "$sim"
}
finish() {
	violations
	if cat "$w"/dev*.log 2>/dev/null | grep -q $'\r'; then bad "boink dev's output has CR line ends"; else ok "no CR in the output of boink dev"; fi
	if [ $fails -ne 0 ]; then
		echo "--- boink dev"
		for f in "$w"/dev*.log; do sed 's/^/  /' "$f"; done
		for f in "$sim"/app-*.log "$w"/hand.log; do [ -f "$f" ] && { echo "--- ${f#"$w"/}" && tail -n 30 "$f" | sed 's/^/  /'; }; done
		[ -f "$sim/link.log" ] && { echo "--- link.log" && tail -n 20 "$sim/link.log"; }
		echo "dev-ios: $fails failed (files in $w)"
		exit 1
	fi
	echo "dev-ios: pass in $(($(date +%s) - t0)) s"
	exit 0
}
# The counts the app shows in the dumps of its log $1 before its dev loop.
count() { sed -n '/^> dev /q;p' "$1" | grep -oE '\(text [^)]*"[0-9]+"\)' | grep -oE '"[0-9]+"' | tr -d '"' | tr '\n' ' '; }
# The dev files of the app's container of now.
files() { echo "$sim/containers/$(cat "$sim/container")/Library/boink-dev"; }

# ---- mac: the real simulator ----
now() { perl -MTime::HiRes=time -e 'printf "%.1f\n", time'; }
took() { # what start
	local s
	s=$(awk -v a="$2" -v b="$(now)" 'BEGIN { printf "%.1f", b - a }')
	echo "time: $1: $s s" | tee -a "$w/times.txt"
}
shot() { xcrun simctl io booted screenshot "$w/$1.png" >/dev/null 2>&1 || echo "no screenshot $1"; }
dev_files() { echo "$(xcrun simctl get_app_container booted dev.boink.host data)/Library/boink-dev"; }
# Ctrl-C in a terminal: SIGINT to boink's process group (`set -m` gives it one).
interrupt() { # build
	local t code=0
	t=$(now)
	kill -INT -- "-$pid"
	wait "$pid" || code=$?
	pid=
	took "Ctrl-C to the end of boink dev" "$t"
	check "SIGINT ends boink dev (exit 0, was $code)" [ $code -eq 0 ]
	check "build $1 ends on the quit file" grep -q "boink dev: build $1 ended on the quit file" "$log"
}
mac() {
	set -m
	export SIMCTL_CHILD_BOINK_IOS_PROBE=3
	xcrun simctl uninstall booted dev.boink.host >/dev/null 2>&1 || true
	t0=$(date +%s)
	local t t2
	t=$(now)
	"$boink" dev --roc="$roc" --max-seconds=900 "$app" >"$log" 2>&1 &
	pid=$!
	step 600 "$log" 'boink dev: started build 1' "1: build 1 starts on the simulator"
	took "boink dev to build 1 started (host libraries, build, link, install, launch)" "$t"
	step 60 "$log" '\[host\] dev: on \(state .*, build 1\)' "1: the app's lines reach the terminal while it runs"
	step 60 "$log" 'ios probe: texts 3\|-\|Reset\|\+' "1: 3 presses of +"

	t=$(now)
	perl -pi -e 's#>Reset</button>#>Zero</button>#' "$tpl"
	step 60 "$log" 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
	step 30 "$log" '\[host\] dev: markup 1 swapped' "2: the app swaps the markup"
	took "markup edit to the swap in the app" "$t"
	sleep 1
	shot 2-markup

	t=$(now)
	perl -pi -e 's#count = count \+ 1\}#count = count + 10}#' "$tpl"
	step 300 "$log" 'boink dev: build 2 ok' "3: a handler edit builds"
	step 30 "$log" 'boink dev: build 1 ended on the quit file' "3: build 1 ends on the quit file"
	step 120 "$log" 'boink dev: started build 2' "3: build 2 starts"
	took "handler edit to build 2 started" "$t"
	step 60 "$log" '\[host\] dev: model kept' "3: the model is kept"
	step 60 "$log" 'ios probe: texts 33\|-\|Zero\|\+' "3: the kept 3, then 33 by the new handler"
	took "handler edit to the new handler's count (with the probe's 1 s)" "$t"

	t=$(now)
	perl -pi -e 's#count = count \+ 10\}#count = count + no_such_name}#' "$tpl"
	step 300 "$log" 'boink dev: build 3 failed' "4: a compile error fails the build"
	step 30 "$log" '\[host\] dev: build error shown' "4: the app shows the report"
	took "compile error to the report on the app" "$t"
	check "4: the report in dev-error names the error" grep -q 'no_such_name' "$(dev_files)/dev-error"
	check "4: build 2 runs on" [ "$(grep -c 'boink dev: build 2 ended' "$log")" = 0 ]
	sleep 1
	shot 4-error

	t=$(now)
	perl -pi -e 's#count = count \+ no_such_name\}#count = count + 100}#' "$tpl"
	step 300 "$log" 'boink dev: build 4 ok' "5: the fixed handler builds"
	step 30 "$log" 'boink dev: build 2 ended on the quit file' "5: build 2 ends on the quit file"
	step 120 "$log" 'boink dev: started build 4' "5: build 4 starts"
	step 60 "$log" 'ios probe: texts 333\|' "5: the kept 33, then 333"
	took "fix to the new handler's count" "$t"
	sleep 1
	check "5: dev-error is empty" [ ! -s "$(dev_files)/dev-error" ]
	check "5: build 4 shows no report" [ "$(sed -n '/boink dev: build 4 ok/,$p' "$log" | grep -c 'build error shown')" = 0 ]
	shot 5-fixed
	interrupt 4

	# The app is started with no boink dev (333 is its saved model), then a session begins.
	rm -f "$(dev_files)/dev-state.quit"
	SIMCTL_CHILD_BOINK_IOS_PROBE=0 SIMCTL_CHILD_BOINK_DEV_STATE="$(dev_files)/dev-state" \
		xcrun simctl launch --console-pty --terminate-running-process booted dev.boink.host >"$w/hand.log" 2>&1 &
	hand=$!
	step 120 "$w/hand.log" 'ios probe: texts 333\|' "6: the app runs by hand with its model"
	log=$w/dev2.log
	t2=$(now)
	URL_SCHEME=boinkdev "$boink" dev --roc="$roc" --no-host-build --max-seconds=600 "$app" >"$log" 2>&1 &
	pid=$!
	step 300 "$log" 'boink dev: the running app ended on the quit file' "6: the running app ends on the quit file"
	step 120 "$log" 'boink dev: started build 1' "6: build 1 starts"
	took "a second session to build 1 started (--no-host-build)" "$t2"
	step 60 "$log" 'ios probe: texts 633\|' "6: the model of the app that ran is kept (333, then 633)"
	check "6: the app opens the URL_SCHEME links" grep -q boinkdev <(plutil -p "$w/app/.boink/app/ios/next.app/Info.plist")
	interrupt 1
	grep -E 'boink dev: (build|markup) [0-9]+ .* ms' "$w"/dev*.log | sed 's/.*boink dev: /time: boink: /' | tee -a "$w/times.txt"
	[ -n "${GITHUB_STEP_SUMMARY:-}" ] && { echo '```' && cat "$w/times.txt" && echo '```'; } >>"$GITHUB_STEP_SUMMARY"
	finish
}
[ "$mode" = mac ] && mac

# ---- linux: the fake simulator ----
printf '%s\n' 'start' 'dump' 'click button "+"' 'click button "+"' 'click button "+"' 'dump' 'dev 400000' >"$w/steps.txt"
export XCRUN=$root/tests/ios/fake_simctl.py IOS_SH=$root/tests/ios/fake_ios.sh
export FAKE_SIM_DIR=$sim FAKE_SIM_STEPS=$w/steps.txt FAKE_ROC=$roc FAKE_APP=$app FAKE_ZIG=$zig FAKE_HOST_A=$host
# boink's `zig build ios-engine anim-test`: recorded only.
printf '#!/bin/sh\necho "zig $*" >>"$FAKE_SIM_DIR/calls"\n' >"$w/zig.sh"
chmod +x "$w/zig.sh"
export ZIG=$w/zig.sh
unset BOINK_DEV_LINK BOINK

a1=$sim/app-1.log a2=$sim/app-2.log a3=$sim/app-3.log
S=0FAKE000-0000-0000-0000-000000000001

t0=$(date +%s)
"$boink" dev --roc="$roc" --max-builds=7 --max-seconds=400 "$app" >"$log" 2>&1 &
pid=$!
step 300 "$log" "boink dev: started build 1 on $S" "1: build 1 starts on the simulator"
check "1: ios, arm64mac, level 2" grep -q "boink dev: ios $S (arm64mac), level 2" "$log"
check "1: the host libraries, then link, install and launch" [ "$(grep -E '^(zig|ios.sh|simctl (install|get_app_container|launch))' "$sim/calls" | awk '{ print $1, $2, $3 }' | cut -d' ' -f1,2 | tr '\n' ,)" = "zig build,ios.sh live-host,ios.sh link,simctl get_app_container,simctl install,simctl get_app_container,simctl launch," ]
check "1: the zig steps of the link's libraries" grep -qx 'zig build ios-engine anim-test' "$sim/calls"
step 30 "$a1" '\[host\] dev: on \(state .*, build 1\)' "1: the app is the dev build with BOINK_DEV_BUILD=1"
step 30 "$a1" '^> dev 400000' "1: 3 clicks, then the dev loop"
check "1: the counts are 0 and 3" [ "$(count "$a1")" = "0 3 " ]
step 30 "$log" '\[host\] dev: on \(state .*, build 1\)' "1: the app's lines reach the terminal while it runs"
c1=$(cat "$sim/container")

# Step 2: markup only (level 2).
perl -pi -e 's#>Reset</button>#>Zero</button>#' "$tpl"
step 30 "$log" 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
step 30 "$a1" '\[host\] dev: markup 1 swapped' "2: the app swaps the markup"
step 10 "$a1" '"Zero"' "2: the new label shows"
check "2: dev-specs starts with 'specs 1 1'" [ "$(head -n 1 "$(files)/dev-specs")" = "specs 1 1" ]

# Step 3: a handler edit (code: a build; the model is kept, level 3).
perl -pi -e 's#count = count \+ 1\}#count = count + 10}#' "$tpl"
check "3: the handler edit was made" grep -q 'count = count + 10' "$tpl"
step 300 "$log" 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 "$log" 'boink dev: build 1 ended on the quit file' "3: build 1 ends on the quit file"
step 10 "$a1" '^fake-sim: exit 0' "3: build 1 exits 0"
check "3: build 1 saved the model" grep -q '\[host\] dev: state saved (with the model)' "$log"
step 30 "$log" 'boink dev: started build 2' "3: build 2 starts"
check "3: the install moved the container" [ "$(cat "$sim/container")" != "$c1" ]
check "3: the old container path is not made again" [ ! -e "$sim/containers/$c1" ]
check "3: no dev-specs of build 1 at the start" [ ! -e "$(files)/dev-specs" ]
check "3: no dev-error of before at the start" [ ! -e "$(files)/dev-error" ]
step 30 "$a2" '\[host\] dev: on \(state .*, build 2\)' "3: the app has BOINK_DEV_BUILD=2"
step 30 "$a2" '^> dev 400000' "3: build 2 runs its steps"
check "3: the model is kept" grep -q '\[host\] dev: model kept ([0-9]* bytes)' "$a2"
check "3: the kept 3, then 33 by the new handler" [ "$(count "$a2")" = "3 33 " ]

# Step 4: a markup edit against build 2.
perl -pi -e 's#>Zero</button>#>Clear</button>#' "$tpl"
step 30 "$log" 'boink dev: markup 2 with no build' "4: a markup edit after the build runs no build"
step 30 "$a2" '\[host\] dev: markup 2 swapped' "4: the app swaps the markup of build 2"
check "4: dev-specs starts with 'specs 2 2'" [ "$(head -n 1 "$(files)/dev-specs")" = "specs 2 2" ]

# Step 5: a compile error: the report over the running app.
perl -pi -e 's#count = count \+ 10\}#count = count + no_such_name}#' "$tpl"
step 300 "$log" 'boink dev: build 3 failed' "5: a compile error fails the build"
step 30 "$a2" '^dev error \[.' "5: the report reaches the app (dev-error)"
check "5: the report names the error" grep -q 'no_such_name' "$(files)/dev-error"
check "5: build 2 runs on" [ ! -e "$a3" ]
check "5: build 2 has not ended" [ "$(grep -c '^fake-sim: exit' "$a2")" = 0 ]

# Step 6: the fix (other code than build 2, so it is a build).
perl -pi -e 's#count = count \+ no_such_name\}#count = count + 100}#' "$tpl"
step 300 "$log" 'boink dev: build 4 ok' "6: the fixed handler builds"
step 30 "$log" 'boink dev: started build 4' "6: build 4 starts"
step 10 "$a2" '^fake-sim: exit 0' "6: build 2 exits 0 on the quit file"
step 30 "$a3" '\[host\] dev: on \(state .*, build 4\)' "6: the app has BOINK_DEV_BUILD=4"
step 30 "$a3" '^> dev 400000' "6: build 4 runs its steps"
check "6: the kept 33, then 333" [ "$(count "$a3")" = "33 333 " ]
sleep 0.5
check "6: dev-error is empty" [ ! -s "$(files)/dev-error" ]
check "6: the new app shows no error" [ "$(grep -c '^dev error \[.' "$a3")" = 0 ]

# Step 6b: a compile error, then the code of the running build again: the error goes, no build.
cp "$tpl" "$w/Counter.good"
perl -pi -e 's#count = count \+ 100\}#count = count + no_such_name}#' "$tpl"
step 300 "$log" 'boink dev: build 5 failed' "6b: a compile error fails the build"
step 30 "$a3" '^dev error \[.' "6b: the report reaches the app"
cp "$w/Counter.good" "$tpl"
step 30 "$log" 'boink dev: markup 3 with no build' "6b: the running build's code runs no build"
step 30 "$a3" '\[host\] dev: markup 3 swapped' "6b: the app swaps the markup"
step 10 "$a3" '^dev error \[\]' "6b: the app's error is cleared"
check "6b: dev-error is empty" [ ! -s "$(files)/dev-error" ]

# Step 6c: a compile error outside the templates, then a markup edit: a build, the error stays.
cp "$app" "$w/app.good"
echo 'this is not roc' >>"$app"
step 300 "$log" 'boink dev: build 6 failed' "6c: a broken app.roc fails the build"
step 30 "$a3" 'this is not roc' "6c: the report reaches the app"
# boink takes its file stamp after a build: an edit before that is not seen.
sleep 1
perl -pi -e 's#>Clear</button>#>Back</button>#' "$tpl"
step 300 "$log" 'boink dev: build 7 failed' "6c: a markup edit over a broken app.roc builds"
check "6c: no markup swap" [ "$(grep -c 'boink dev: markup 4' "$log")" = 0 ]
check "6c: dev-error stays" [ -s "$(files)/dev-error" ]

# Step 7: the end.
cp "$w/app.good" "$app"
code=0
wait "$pid" || code=$?
pid=
check "7: boink dev ends (exit 0, was $code)" [ $code -eq 0 ]
check "7: the app ends on the quit file" grep -q 'boink dev: build 4 ended on the quit file' "$log"
check "7: the app exits 0" grep -qx 'fake-sim: exit 0' "$a3"
check "7: no forced stop" [ "$(grep -c '^simctl terminate' "$sim/calls")" = 0 ]

# Step 8: a launch that fails on a rebuild; the next build starts. A shell with job control:
# boink has its own process group, and SIGINT is not ignored.
new_sim
set -m
log=$w/dev2.log a4=$sim/app-1.log a5=$sim/app-2.log
"$boink" dev --roc="$roc" --no-host-build --max-seconds=400 "$app" >"$log" 2>&1 &
pid=$!
step 300 "$log" 'boink dev: started build 1' "8: build 1 starts"
step 30 "$a4" '^> dev 400000' "8: build 1 runs its steps"
check "8: --no-host-build builds no host libraries" [ "$(grep -cE '^zig|^ios.sh live-host' "$sim/calls")" = 0 ]
touch "$sim/fail-launch"
perl -pi -e 's#count = count \+ 100\}#count = count + 2}#' "$tpl"
step 300 "$log" "boink dev: the app did not start on $S \\(simctl launch: Simulator device failed to launch" "8: the failed launch is told"
check "8: build 2 is not said to run" [ "$(grep -c 'boink dev: started build 2' "$log")" = 0 ]
perl -pi -e 's#count = count \+ 2\}#count = count + 5}#' "$tpl"
step 300 "$log" 'boink dev: started build 3' "8: the next good build starts"
step 30 "$a5" '^> dev 400000' "8: it runs its steps"
check "8: it keeps the model of build 1" grep -q '\[host\] dev: model kept' "$a5"

# Step 9: Ctrl-C in a terminal: SIGINT to the whole process group.
kill -INT -- "-$pid"
code=0
wait "$pid" || code=$?
pid=
check "9: SIGINT ends boink dev (exit 0, was $code)" [ $code -eq 0 ]
check "9: the app ends on the quit file" grep -q 'boink dev: build 3 ended on the quit file' "$log"
check "9: the app exits 0" grep -qx 'fake-sim: exit 0' "$a5"

# Step 10: the app runs with no boink dev; a session starts with URL_SCHEME, its app says nothing.
rm -f "$(files)/dev-state.quit"
SIMCTL_CHILD_BOINK_DEV_STATE="$(files)/dev-state" "$XCRUN" simctl launch --console-pty --terminate-running-process $S dev.boink.host >"$w/hand.log" 2>&1 &
hand=$!
step 30 "$w/hand.log" '> dev 400000' "10: the app runs by hand"
touch "$sim/silent-launch"
check "10: no URL_SCHEME, no --scheme" [ "$(grep -c -- '--scheme' "$sim/calls")" = 0 ]
log=$w/dev4.log
URL_SCHEME=boinkdev "$boink" dev --roc="$roc" --no-host-build --max-seconds=400 "$app" >"$log" 2>&1 &
pid=$!
step 30 "$log" 'boink dev: the running app ended on the quit file' "10: the running app ends on the quit file"
step 300 "$log" 'boink dev: build 1 ok' "10: build 1"
step 30 "$log" 'boink dev: started build 1' "10: a silent app has started within 30 s"
check "10: it printed nothing" [ "$(grep -c '\[host\]' "$log")" = 0 ]
check "10: ios.sh link has --scheme boinkdev" grep -q -- '^ios.sh link .* --scheme boinkdev$' "$sim/calls"
n=1
while [ -f "$sim/app-$((n + 1)).log" ]; do n=$((n + 1)); done
a6=$sim/app-$n.log
step 30 "$a6" '^> dev 400000' "10: it runs its steps"
check "10: it keeps the model of the app that ran" [ "$(count "$a6" | awk '{ print $1 }')" = "$(count "$w/hand.log" | awk '{ print $NF }')" ]
kill -INT -- "-$pid"
code=0
wait "$pid" || code=$?
pid= hand=
check "10: SIGINT ends boink dev (exit 0, was $code)" [ $code -eq 0 ]
set +m

# Step 11: the first launch fails: exit 1.
new_sim
touch "$sim/fail-launch"
log=$w/dev3.log
timeout 300 "$boink" dev --roc="$roc" --no-host-build --max-seconds=60 "$app" >"$log" 2>&1
code=$?
check "11: a first launch that fails ends boink dev with exit 1 (was $code)" [ $code -eq 1 ]
check "11: with the message" grep -q "boink dev: the app did not start on $S (simctl launch: Simulator device failed to launch" "$log"
check "11: no build is said to run" [ "$(grep -c 'boink dev: started' "$log")" = 0 ]
finish
