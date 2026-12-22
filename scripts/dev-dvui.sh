#!/usr/bin/env bash
# `boink dev` on a DVUI app (docs/TEMPLATES_DESIGN.md 12.1, "Dev mode on DVUI and macOS"),
# headless: a copy of examples/dvui/counter in .tmp/dev-dvui/app/ (three levels deep, as
# the example, so the header's paths hold) runs as its dev build (`dev: {}` and `keep` added to
# the copy's `App.{ ... }`, which names `ops` as the example does), linked with the headless
# host (zig build dvui-dev-host) by the script in BOINK_DEV_LINK, on a script (`--script`, the
# `dev MS` step). No window.
#
# | Step | Edit                                 | Want                                                       |
# |------|--------------------------------------|------------------------------------------------------------|
# | 1    | none: build 1, 3 clicks on +         | the copy gets `dev` and `keep`: `on main`; level 2  |
# | 2    | the + button's label (markup)        | no build; `dev-specs` starts `specs 1 1`; the host swaps;  |
# |      |                                      | the tree has "add" and the count 3                         |
# | 3    | the + handler (code)                 | build 2; build 1 ends (exit 0) and saves the model;        |
# |      |                                      | `[host] dev: model kept`; 33 after 3 clicks of the new +10 |
# | 4    | the label again (markup)             | `specs 2 2` against build 2's own spec; the host swaps     |
# | 5    | a name that is not there in + (code) | build 3 fails; `error shown (N lines)`; build 2 runs on     |
# | 6    | the handler put back                 | `error cleared` with no build                              |
# | 7    | a touch of app.roc                   | boink ends (--max-builds=3), which ends the app (exit 0)   |
# The state file of an earlier session has `window main 40 50 500 300`: each build logs
# `place 40 50 500 300`, so build 1 wrote it back (no window here: the host keeps it).
# The host never prints `markup N is for build M`.
#
# Usage: scripts/dev-dvui.sh <roc> [host.o]   (host.o: zig-out/dvui-dev/host.o). Run after
# `zig build boink dvui-dev-host` (BOINK: another boink). Exit 0 when every check holds.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=${1:-}
[ -n "$roc" ] || { echo "usage: scripts/dev-dvui.sh <roc> [host.o]" >&2; exit 2; }
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
host=${2:-$root/zig-out/dvui-dev/host.o}
[ -f "$host" ] || { echo "dev-dvui: no $host (zig build dvui-dev-host)" >&2; exit 2; }
host=$(cd "$(dirname "$host")" && pwd)/$(basename "$host")
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }
zig=${ZIG:-$root/tools/zig/zig}

w=$root/.tmp/dev-dvui
app=$w/app/app.roc tpl=$w/app/Counter.boink steps=$w/steps.txt log=$w/dev.log
sdir=$w/app/.boink/app
rm -rf "$w"
mkdir -p "$w/app" "$sdir"
printf 'window main 40 50 500 300\n' >"$sdir/dev-state"
cp examples/dvui/counter/app.roc "$app"
cp examples/dvui/counter/Counter.boink "$tpl"
# zig cc takes an archive by its extension: the build's output gets one.
printf '#!/bin/sh\ncp "$1" "$1.a" && "%s" cc -o "$2" "%s" "$1.a"; c=$?; rm -f "$1.a"; exit $c\n' "$zig" "$host" >"$w/link.sh"
chmod +x "$w/link.sh"
export BOINK_DEV_LINK=$w/link.sh
printf '%s\n' 'click button#inc' 'click button#inc' 'click button#inc' 'dev 400000' >"$steps"
fails=0
bad() { echo "FAIL dev-dvui: $1"; fails=$((fails + 1)); }
ok() { echo "PASS dev-dvui: $1"; }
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
step() { if wait_for "$1" "$2"; then ok "$3"; else bad "$3 (no line matching '$2' within $1 s)"; fi; }

t0=$(date +%s)
timeout 500 "$boink" dev --roc="$roc" --max-builds=3 --max-seconds=400 "$app" -- --script "$steps" >"$log" 2>&1 &
pid=$!
step 300 'boink dev: started build 1' "1: build 1 starts"
step 30 '\[host\] dev: on \(state .*, build 1\)' "1: the app is the dev build with BOINK_DEV_BUILD=1"
grep -qx "on main" "$w/app/.boink/app.keep" && grep -qx 'main = App.{ init!, view, ops, dev: {}, keep }' "$sdir/app.roc" && ok "1: keep state on main (dev and keep added to the copy)" || bad "1: keep state $(cat "$w/app/.boink/app.keep" 2>&1)"
grep -q 'boink dev: dvui, level 2' "$log" && ok "1: level 2" || bad "1: not level 2: $(grep -m1 'boink dev: dvui' "$log")"
step 30 '^dev start' "1: 3 clicks, then the dev loop"
step 10 '\[host\] dev: place 40 50 500 300' "1: the window's place is read from the state file"

# Step 2: markup only.
perl -pi -e 's#>\+</button>#>add</button>#' "$tpl"
step 30 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
head -1 "$sdir/dev-specs" 2>/dev/null | grep -qx 'specs 1 1' && ok "2: dev-specs starts with 'specs 1 1'" || bad "2: dev-specs head: $(head -c 40 "$sdir/dev-specs" 2>&1 | head -1)"
step 30 '\[host\] dev: markup 1 swapped' "2: the host swaps the markup"
step 10 '^dev swap' "2: the swap's tree"
sleep 0.5
sed -n '/^dev swap/,$p' "$log" | grep -q '>add</button>' && ok "2: the new label shows" || bad "2: no \"add\" in the tree after the swap"
sed -n '/^dev swap/,$p' "$log" | grep -q '>3</label>' && ok "2: the count 3 stays" || bad "2: no count 3 after the swap"

# Step 3: a handler edit (code: a build).
perl -pi -e 's#count = count \+ 1#count = count + 10#' "$tpl"
grep -q 'count = count + 10' "$tpl" || bad "3: the handler edit was not made (Counter.boink changed)"
step 300 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 'boink dev: build 1 ended \(exit 0\)' "3: build 1 ends on SIGTERM with exit 0"
grep -q '\[host\] dev: state saved (with the model)' "$log" && ok "3: build 1 saved the model" || bad "3: no 'state saved (with the model)' line"
step 30 'boink dev: started build 2' "3: build 2 starts"
step 30 '\[host\] dev: on \(state .*, build 2\)' "3: the app has BOINK_DEV_BUILD=2"
step 30 '\[host\] dev: model kept \([0-9]+ bytes\)' "3: the model is kept over the build"
[ "$(grep -c '\[host\] dev: place 40 50 500 300' "$log")" = 2 ] && ok "3: build 1 wrote the window's place" || bad "3: build 2 has no 'place 40 50 500 300'"
wait_for 30 'build 2\)' >/dev/null
sleep 1
sed -n '/build 2)/,$p' "$log" | sed -n '/^dev start/,/^$/p' | grep -q '>33</label>' && ok "3: the new handler runs on the kept model (33)" || bad "3: no count 33 at build 2's dev start"

# Step 4: a markup edit against build 2.
perl -pi -e 's#>add</button>#>plus</button>#' "$tpl"
step 30 'boink dev: markup 2 with no build' "4: a markup edit after the build runs no build"
head -1 "$sdir/dev-specs" 2>/dev/null | grep -qx 'specs 2 2' && ok "4: dev-specs starts with 'specs 2 2'" || bad "4: dev-specs head: $(head -c 40 "$sdir/dev-specs" 2>&1 | head -1)"
step 30 '\[host\] dev: markup 2 swapped' "4: the host swaps the markup of build 2"

# Step 5: an error in the code; step 6: the code of the running build again.
perl -pi -e 's#count = count \+ 10#count = count + nosuchname#' "$tpl"
step 300 'boink dev: build 3 failed' "5: the build of an unknown name fails"
step 30 '\[host\] dev: error shown \([0-9]+ lines\)' "5: the app shows the report"
grep -q 'nosuchname' "$sdir/dev-error" && ok "5: dev-error names the error" || bad "5: dev-error: $(head -c 200 "$sdir/dev-error" 2>&1)"
sleep 1
perl -pi -e 's#count = count \+ nosuchname#count = count + 10#' "$tpl"
step 60 '\[host\] dev: error cleared' "6: the fix clears the report"

touch "$app"
code=0
wait "$pid" || code=$?
[ $code -eq 0 ] && ok "7: boink dev ends (exit 0)" || bad "7: boink dev exit $code"
grep -q 'boink dev: build 2 ended (exit 0)' "$log" && ok "7: build 2 ends on SIGTERM with exit 0" || bad "7: build 2 did not end with exit 0"
grep -q '\[host\] dev: markup [0-9]* is for build' "$log" && bad "the host saw a dev-specs file of another build: $(grep -m1 'is for build' "$log")" || ok "no dev-specs file of another build"
grep -qx 'window main 40 50 500 300' "$sdir/dev-state" && ok "7: the state file has the window's place" || bad "7: state file: $(cat "$sdir/dev-state" 2>&1)"
grep -q '^FAIL\|FAILED\|render law broken\|engine check:' "$log" && bad "the app's log has failures: $(grep -m3 'FAIL\|render law\|engine check' "$log")"
echo "dev-dvui: $(($(date +%s) - t0)) s"
[ $fails -eq 0 ] && echo "dev-dvui: pass" || echo "dev-dvui: $fails failed (log $log)"
[ $fails -eq 0 ]
