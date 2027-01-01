#!/usr/bin/env bash
# `boink dev` on a macOS app (docs/TEMPLATES_DESIGN.md 12.1, "Dev mode on DVUI and macOS"),
# headless: a copy of examples/macos/counter in .tmp/dev-macos/app/ (three levels deep,
# as the example, so the header's paths hold) runs as its dev build (`dev: {}` in the copy's
# `App.{ ... }`).
#
#   scripts/dev-macos.sh linux <roc> <libhost.a>   the Linux test host (zig build macos-linux):
#                                                  boink dev (BOINK_DEV_LINK) links the app's archive with
#                                                  it; a step list clicks and runs `dev MS`
#   scripts/dev-macos.sh mac <roc>                 the Mac: the real host (scripts/macos.sh host),
#                                                  a window; no clicks, the log lines only
#
# | Step | Edit                                 | Want                                                       |
# |------|--------------------------------------|------------------------------------------------------------|
# | 1    | none: build 1 (linux: 3 clicks on +) | the copy gets `dev` and `keep`: `on main`                  |
# | 2    | the Reset button's label (markup)    | no build; `dev-specs` starts `specs 1 1`; the host swaps;  |
# |      |                                      | (linux) the tree has "Zero" and the count 3                |
# | 3    | the + handler (code)                 | build 2; build 1 ends (exit 0) and saves the model;        |
# |      |                                      | `[host] dev: model kept`; (linux) count 3 at the start,    |
# |      |                                      | 33 after 3 clicks of the new +10                           |
# | 4    | the label again (markup)             | `specs 2 2` against build 2's own spec; the host swaps     |
# | 4b   | a compile error, then undone         | build 3 fails; no build to undo; `dev-error` empty         |
# | 5    | a touch of app.roc                   | boink ends (--max-builds=3), which ends the app (exit 0)   |
# The host never prints `markup N is for build M` (a stale or wrong build number).
# Runs under BSD tools (macOS) as under Linux. Exit 0 when every check holds. Run from anywhere, after `zig build boink` (BOINK: another boink).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
mode=${1:-} roc=${2:-}
[ "$mode" = linux ] || [ "$mode" = mac ] || { echo "usage: scripts/dev-macos.sh linux <roc> <libhost.a> | mac <roc>" >&2; exit 2; }
[ -n "$roc" ] || { echo "dev-macos: no roc" >&2; exit 2; }
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }

w=$root/.tmp/dev-macos
app=$w/app/app.roc tpl=$w/app/Counter.boink steps=$w/steps.txt log=$w/dev.log
sdir=$w/app/.boink/app
rm -rf "$w"
mkdir -p "$w/app"
cp examples/macos/counter/app.roc "$app"
cp examples/macos/counter/Counter.boink "$tpl"
args=()
if [ "$mode" = linux ]; then
	host=${3:-}
	[ -f "$host" ] || { echo "dev-macos: no Linux test host $host (zig build macos-linux)" >&2; exit 2; }
	host=$(cd "$(dirname "$host")" && pwd)/$(basename "$host")
	zig=${ZIG:-$root/tools/zig/zig}
	# zig cc takes an archive by its extension: the build's output gets one.
	printf '#!/bin/sh\ncp "$1" "$1.a" && "%s" cc -target x86_64-linux-gnu -o "$2" "%s" "$1.a"; c=$?; rm -f "$1.a"; exit $c\n' "$zig" "$host" >"$w/link.sh"
	chmod +x "$w/link.sh"
	export BOINK_DEV_LINK=$w/link.sh
	printf '%s\n' 'start' 'dump' 'click button "+"' 'click button "+"' 'click button "+"' 'dump' 'dev 400000' >"$steps"
	args=(-- "$steps")
fi
fails=0
bad() { echo "FAIL dev-macos: $1"; fails=$((fails + 1)); }
ok() { echo "PASS dev-macos: $1"; }
# Wait at most $1 s for a line of the log that matches $2.
wait_for() {
	local t=0
	while [ $t -lt $(($1 * 10)) ]; do
		grep -qE "$2" "$log" 2>/dev/null && return 0
		kill -0 "$pid" 2>/dev/null || break
		sleep 0.1
		t=$((t + 1))
	done
	grep -qE "$2" "$log" 2>/dev/null
}
step() { # seconds regex message
	if wait_for "$1" "$2"; then ok "$3"; else bad "$3 (no line matching '$2' within $1 s)"; fi
}

t0=$(date +%s)
# boink's --max-seconds bounds the run; timeout (gtimeout on a Mac with coreutils) is a second bound.
to=$(command -v timeout || command -v gtimeout || true)
${to:+$to 500} "$boink" dev --roc="$roc" --max-builds=3 --max-seconds=400 "$app" ${args[@]+"${args[@]}"} >"$log" 2>&1 &
pid=$!
step 300 'boink dev: started build 1' "1: build 1 starts"
step 30 '\[host\] dev: on \(state .*, build 1\)' "1: the app is the dev build with BOINK_DEV_BUILD=1"
grep -qx "on main" "$w/app/.boink/app.keep" && grep -qx 'main = App.{ init!, view, ops, dev: {}, keep }' "$sdir/app.roc" && ok "1: keep state on main (dev and keep added to the copy)" || bad "1: keep state $(cat "$w/app/.boink/app.keep" 2>&1)"
grep -q 'boink dev: macos, level 2' "$log" && ok "1: level 2" || bad "1: not level 2: $(grep -m1 'boink dev: macos' "$log")"
[ "$mode" = linux ] && step 30 '^> dev 400000' "1: 3 clicks, then the dev loop"

# Step 2: markup only.
perl -pi -e 's#>Reset</button>#>Zero</button>#' "$tpl"
step 30 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
head -1 "$sdir/dev-specs" 2>/dev/null | grep -qx 'specs 1 1' && ok "2: dev-specs starts with 'specs 1 1'" || bad "2: dev-specs head: $(head -c 40 "$sdir/dev-specs" 2>&1 | head -1)"
step 30 '\[host\] dev: markup 1 swapped' "2: the host swaps the markup"
if [ "$mode" = linux ]; then
	step 10 '^dev swap' "2: the swap's records applied"
	sleep 0.5
	sed -n '/^dev swap/,$p' "$log" | grep -q '"Zero"' && ok "2: the new label shows" || bad "2: no \"Zero\" in the tree after the swap"
	sed -n '/^dev swap/,$p' "$log" | grep -q '"3"' && ok "2: the count 3 stays" || bad "2: no count 3 after the swap"
fi

# Step 3: a handler edit (code: a build).
perl -pi -e 's#count = count \+ 1#count = count + 10#' "$tpl"
grep -q 'count = count + 10' "$tpl" || bad "3: the handler edit was not made (Counter.boink changed)"
step 300 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 'boink dev: build 1 ended \(exit 0\)' "3: build 1 ends on SIGTERM with exit 0"
grep -q '\[host\] dev: state saved (with the model)' "$log" && ok "3: build 1 saved the model" || bad "3: no 'state saved (with the model)' line"
step 30 'boink dev: started build 2' "3: build 2 starts"
[ ! -e "$sdir/dev-specs" ] || [ "$(head -1 "$sdir/dev-specs")" != 'specs 1 1' ] && ok "3: no dev-specs of build 1 at the start" || bad "3: dev-specs of build 1 is still there"
step 30 '\[host\] dev: on \(state .*, build 2\)' "3: the app has BOINK_DEV_BUILD=2"
step 30 '\[host\] dev: model kept \([0-9]+ bytes\)' "3: the model is kept over the build"
if [ "$mode" = linux ]; then
	step 30 '\[host\] dev: model kept[^$]*' "3: build 2 loads the model"
	# Build 2's transcript: after its `dev: on` line, the first dump has 3, the second 33.
	wait_for 30 '^> dev 400000' >/dev/null
	sleep 0.5
	b2=$(sed -n '/build 2)/,$p' "$log")
	grep -q '"3")' <<<"$(sed -n '1,/^> click/p' <<<"$b2")" && ok "3: build 2 starts with the count 3" || bad "3: build 2 does not start with the count 3"
	grep -q '"33"' <<<"$b2" && ok "3: the new handler runs on the kept model (33)" || bad "3: no count 33 in build 2"
fi

# Step 4: a markup edit against build 2.
perl -pi -e 's#>Zero</button>#>Clear</button>#' "$tpl"
step 30 'boink dev: markup 2 with no build' "4: a markup edit after the build runs no build"
head -1 "$sdir/dev-specs" 2>/dev/null | grep -qx 'specs 2 2' && ok "4: dev-specs starts with 'specs 2 2'" || bad "4: dev-specs head: $(head -c 40 "$sdir/dev-specs" 2>&1 | head -1)"
step 30 '\[host\] dev: markup 2 swapped' "4: the host swaps the markup of build 2"

# Step 4b: a compile error, then the code of the running build again: the error goes, no build.
cp "$tpl" "$w/Counter.good"
perl -pi -e 's#count = count \+ 10#count = count + no_such_name#' "$tpl"
step 300 'boink dev: build 3 failed' "4b: a compile error fails the build"
[ -s "$sdir/dev-error" ] && ok "4b: the report is in dev-error" || bad "4b: dev-error is empty"
[ "$mode" = linux ] && step 30 '^dev error \[.' "4b: the report reaches the app"
cp "$w/Counter.good" "$tpl"
step 30 'boink dev: markup 3 with no build' "4b: the running build's code runs no build"
step 30 '\[host\] dev: markup 3 swapped' "4b: the host swaps the markup"
[ "$mode" = linux ] && step 10 '^dev error \[\]' "4b: the app's error is cleared"
[ ! -s "$sdir/dev-error" ] && ok "4b: dev-error is empty" || bad "4b: the error stays after the fix"

# The end: one more change after 3 builds ends boink, which ends the app.
touch "$app"
code=0
wait "$pid" || code=$?
[ $code -eq 0 ] && ok "5: boink dev ends (exit 0)" || bad "5: boink dev exit $code"
grep -q 'boink dev: build 2 ended (exit 0)' "$log" && ok "5: build 2 ends on SIGTERM with exit 0" || bad "5: build 2 did not end with exit 0"
grep -q '\[host\] dev: markup [0-9]* is for build' "$log" && bad "the host saw a dev-specs file of another build: $(grep -m1 'is for build' "$log")" || ok "no dev-specs file of another build"
grep -q '^FAIL\|fatal:\|check:' "$log" && bad "the app's log has FAIL lines: $(grep -m3 'FAIL\|fatal:\|check:' "$log")"
echo "dev-macos ($mode): $(($(date +%s) - t0)) s; boink dev's lines:"
grep '^boink dev:\|\[host\] dev: ' "$log" | sed 's/^/  /'
if [ $fails -ne 0 ]; then
	# A failed build's report (the compiler's, the linker's) is in no line above.
	echo "dev-macos ($mode): the first 200 lines of the log:"
	head -n 200 "$log" | sed 's/^/  | /'
fi
[ $fails -eq 0 ] && echo "dev-macos ($mode): pass" || echo "dev-macos ($mode): $fails failed (log $log)"
[ $fails -eq 0 ]
