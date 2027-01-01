#!/usr/bin/env bash
# `boink dev --host=android` with no device (docs/MOBILE_DEV_DESIGN.md 5): the real loop on
# Linux, with a fake adb (tests/android/fake_adb.py, through ADB=). A copy of
# examples/android/counter in .tmp/dev-android/app/ (three levels deep, as the example, so the
# header's paths hold), with its template in lib/components/ and imported by path, is built as
# its x64glibc archive; BOINK_DEV_LINK links it with the
# Android Linux recording sink; the fake's `am start` runs that program, which polls the dev
# files of the fake device (the quit file, `dev-specs`, `dev-error`).
#
#   scripts/dev-android.sh <roc> <host.a>   (zig build dev-android)
#
# | Step | Edit                             | Want                                                        |
# |------|----------------------------------|-------------------------------------------------------------|
# | 1    | none: build 1, 3 clicks on +     | the pushed program starts with BOINK_DEV_BUILD=1            |
# | 2    | the Reset button's label         | no build; `dev-specs`; the app swaps; the count 3 stays     |
# | 3    | the + handler (+10)              | build 2; build 1 ends on the quit file, model saved; kept   |
# | 4    | the label again                  | `specs 2 2` against build 2's own spec; the app swaps       |
# | 5    | a compile error in the handler   | build 3 fails; `dev-error` on the app, which runs on        |
# | 6    | the handler fixed (+100)         | build 4; the model kept (33, then 333); no error any more   |
# | 6b   | a compile error, then undone     | build 5 fails; no build to undo; the error goes             |
# | 6c   | app.roc broken, then a label     | builds 6 and 7 fail; no swap; the error stays               |
# | 7    | app.roc as before                | boink ends (--max-builds=7), the app ends on the quit file  |
# | 8    | the app started by hand, then    | the app ends on the quit file before `adb install -r`, so   |
# |      | boink dev with a new host APK    | the model is kept (fake Gradle: GRADLE=)                    |
# | 9    | Ctrl-C (SIGINT to the group)     | the app ends on the quit file, `adb logcat` ends, exit 0    |
# | 10   | SIGTERM to boink alone           | the same                                                    |
# | 11   | the counter, then the files of   | build 1: a host with no wgpu-native; build 2: a host again, |
# |      | tests/android/gpu_tpl (a GPU app)| its JNI directory with libwgpu_native.so, the license list  |
# The fake records a call that a device would refuse or boink must not make (a writable
# library, a write in place, an unknown adb call). Exit 0 when every check holds. Run from
# anywhere, after `zig build boink` (BOINK: another boink).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=${1:-} host=${2:-}
[ -n "$roc" ] && [ -f "$host" ] || { echo "usage: scripts/dev-android.sh <roc> <host.a>" >&2; exit 2; }
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
host=$(cd "$(dirname "$host")" && pwd)/$(basename "$host")
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }
zig=${ZIG:-$root/tools/zig/zig}

w=$root/.tmp/dev-android
app=$w/app/app.roc tpl=$w/app/lib/components/Counter.boink log=$w/dev.log
sdir=$w/app/.boink/app
dev=$w/device
files=$dev/data/files/boink-dev
rm -rf "$w"
mkdir -p "$w/app/lib/components" "$dev/data" "$dev/bin"
sed 's#^import Counter$#import /lib/components/Counter#' examples/android/counter/app.roc >"$app"
grep -qx 'import /lib/components/Counter' "$app" || { echo "dev-android: no import of Counter in examples/android/counter/app.roc" >&2; exit 1; }
cp examples/android/counter/Counter.boink "$tpl"
# zig cc takes an archive by its extension: the build's output gets one.
printf '#!/bin/sh\ncp "$1" "$1.a" && "%s" cc -target x86_64-linux-gnu -o "$2" "%s" "$1.a"; c=$?; rm -f "$1.a"; exit $c\n' "$zig" "$host" >"$w/link.sh"
printf '#!/bin/sh\nt=$(readlink /proc/$$/fd/1)\ncase $t in *.tmp) ;; *) echo "write in place: $t" >>"$FAKE_ADB_DIR/violations" ;; esac\nexec %s "$@"\n' "$(command -v cat)" >"$dev/bin/cat"
chmod +x "$w/link.sh" "$dev/bin/cat"
printf '%s\n' 'start' 'dump' 'click button "+"' 'click button "+"' 'click button "+"' 'dump' 'dev 400000' >"$w/steps.txt"
export BOINK_DEV_LINK=$w/link.sh ADB=$root/tests/android/fake_adb.py FAKE_ADB_DIR=$dev FAKE_ADB_STEPS=$w/steps.txt
unset ANDROID_SERIAL

pid=
cleanup() {
	[ -n "$pid" ] && kill "$pid" 2>/dev/null
	[ -f "$dev/logcats" ] && while read -r p; do kill -KILL "$p" 2>/dev/null; done <"$dev/logcats"
	# The apps the fake started (each a process group of its own) and their logcat end with them.
	[ -f "$dev/pids" ] && while read -r p; do kill -KILL -- "-$p" 2>/dev/null; done <"$dev/pids"
}
trap cleanup EXIT
fails=0
bad() { echo "FAIL dev-android: $1"; fails=$((fails + 1)); }
ok() { echo "PASS dev-android: $1"; }
check() { # message command...
	local m=$1
	shift
	if "$@"; then ok "$m"; else bad "$m"; fi
}
# Wait at most $1 s for a line of the file $2 that matches $3. A failed check ends the waits
# for the steps after it sooner: with boink gone there is nothing to wait for.
wait_for() {
	local t=0
	while [ $t -lt $(($1 * 10)) ]; do
		grep -qE -- "$3" "$2" 2>/dev/null && return 0
		kill -0 "$pid" 2>/dev/null || break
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
finish() {
	if [ -f "$dev/violations" ]; then bad "the fake device saw: $(sort -u "$dev/violations" | head -5)"; else ok "no refused and no unknown adb call"; fi
	if [ $fails -ne 0 ]; then
		echo "--- boink dev"
		for f in "$w"/dev*.log; do sed 's/^/  /' "$f"; done
		for f in "$dev"/app-*.log; do echo "--- ${f#"$w"/}" && tail -n 30 "$f" | sed 's/^/  /'; done
		echo "dev-android: $fails failed (files in $w)"
		exit 1
	fi
	echo "dev-android: pass in $(($(date +%s) - t0)) s"
	exit 0
}
# The count the app shows in the first dump of its log $1, and in the last one before its dev loop.
count() { sed -n '/^> dev /q;p' "$1" | grep -oE '\(text [^)]*"[0-9]+"\)' | grep -oE '"[0-9]+"' | tr -d '"' | tr '\n' ' '; }
a1=$dev/app-1.log a2=$dev/app-2.log a3=$dev/app-3.log

t0=$(date +%s)
timeout 500 "$boink" dev --roc="$roc" --no-host-build --max-builds=7 --max-seconds=400 "$app" >"$log" 2>&1 &
pid=$!
step 300 "$log" 'boink dev: started build 1 on emulator-5554' "1: build 1 starts on the device"
check "1: android, x64glibc, level 2" grep -q 'boink dev: android emulator-5554 (x64glibc), level 2' "$log"
grep -qx "on main" "$sdir.keep" && grep -qx 'main = App.{ init!, view, ops, dev: {}, keep }' "$sdir/app.roc" && ok "1: keep state on main" || bad "1: keep state $(cat "$sdir.keep" 2>&1)"
step 30 "$a1" '\[host\] dev: on \(state .*, build 1\)' "1: the app is the dev build with BOINK_DEV_BUILD=1"
step 30 "$a1" '^> dev 400000' "1: 3 clicks, then the dev loop"
check "1: the counts are 0 and 3" [ "$(count "$a1")" = "0 3 " ]
step 30 "$log" '\[host\] dev: on \(state .*, build 1\)' "1: logcat brings the app's lines to the terminal"

# Step 2: markup only (level 2).
perl -pi -e 's#>Reset</button>#>Zero</button>#' "$tpl"
step 30 "$log" 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
step 30 "$a1" '\[host\] dev: markup 1 swapped' "2: the app swaps the markup"
step 10 "$a1" '"Zero"' "2: the new label shows"
check "2: dev-specs starts with 'specs 1 1'" [ "$(head -n 1 "$files/dev-specs")" = "specs 1 1" ]
check "2: the count 3 stays" grep -q '"3"' <(sed -n '/^dev swap/,$p' "$a1")

# Step 3: a handler edit (code: a build; the model is kept, level 3).
perl -pi -e 's#count = count \+ 1\}#count = count + 10}#' "$tpl"
check "3: the handler edit was made" grep -q 'count = count + 10' "$tpl"
step 300 "$log" 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 "$log" 'boink dev: build 1 ended on the quit file' "3: build 1 ends on the quit file"
step 10 "$a1" '^fake-adb: exit 0' "3: build 1 exits 0"
check "3: build 1 saved the model" grep -q '\[host\] dev: state saved (with the model)' "$a1"
step 30 "$log" 'boink dev: started build 2' "3: build 2 starts"
check "3: no dev-specs of build 1 at the start" [ ! -e "$files/dev-specs" ]
step 30 "$a2" '\[host\] dev: on \(state .*, build 2\)' "3: the app has BOINK_DEV_BUILD=2"
step 30 "$a2" '^> dev 400000' "3: build 2 runs its steps"
check "3: the model is kept" grep -q '\[host\] dev: model kept ([0-9]* bytes)' "$a2"
check "3: the kept 3, then 33 by the new handler" [ "$(count "$a2")" = "3 33 " ]

# Step 4: a markup edit against build 2.
perl -pi -e 's#>Zero</button>#>Clear</button>#' "$tpl"
step 30 "$log" 'boink dev: markup 2 with no build' "4: a markup edit after the build runs no build"
step 30 "$a2" '\[host\] dev: markup 2 swapped' "4: the app swaps the markup of build 2"
check "4: dev-specs starts with 'specs 2 2'" [ "$(head -n 1 "$files/dev-specs")" = "specs 2 2" ]

# Step 5: a compile error: the report over the running app.
perl -pi -e 's#count = count \+ 10\}#count = count + no_such_name}#' "$tpl"
step 300 "$log" 'boink dev: build 3 failed' "5: a compile error fails the build"
step 30 "$a2" '^dev error \[.' "5: the report reaches the app (dev-error)"
check "5: the report names the error" grep -q 'no_such_name' "$files/dev-error"
check "5: build 2 runs on" [ ! -e "$a3" ]
check "5: build 2 has not ended" [ "$(grep -c '^fake-adb: exit' "$a2")" = 0 ]

# Step 6: the fix (other code than build 2, so it is a build).
perl -pi -e 's#count = count \+ no_such_name\}#count = count + 100}#' "$tpl"
step 300 "$log" 'boink dev: build 4 ok' "6: the fixed handler builds"
step 30 "$log" 'boink dev: started build 4' "6: build 4 starts"
step 10 "$a2" '^fake-adb: exit 0' "6: build 2 exits 0 on the quit file"
step 30 "$a3" '\[host\] dev: on \(state .*, build 4\)' "6: the app has BOINK_DEV_BUILD=4"
step 30 "$a3" '^> dev 400000' "6: build 4 runs its steps"
check "6: the kept 33, then 333" [ "$(count "$a3")" = "33 333 " ]
sleep 0.5
check "6: dev-error is empty" [ ! -s "$files/dev-error" ]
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
check "6b: dev-error is empty" [ ! -s "$files/dev-error" ]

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
check "6c: dev-error stays" [ -s "$files/dev-error" ]

# Step 7: the end.
cp "$w/app.good" "$app"
code=0
wait "$pid" || code=$?
pid=
check "7: boink dev ends (exit 0, was $code)" [ $code -eq 0 ]
check "7: the app ends on the quit file" grep -q 'boink dev: build 4 ended on the quit file' "$log"
check "7: the app exits 0" grep -qx 'fake-adb: exit 0' "$a3"
check "7: no forced stop" [ "$(grep -c 'am force-stop' "$dev/calls")" = 0 ]
check "no dev-specs file of another build" [ "$(cat "$dev"/app-*.log | grep -c 'is for build')" = 0 ]

# The logcat processes of the fake that still live.
logcats() {
	local p n=0
	while read -r p; do
		case $(sed 's/.*) //' "/proc/$p/stat" 2>/dev/null) in "" | Z*) ;; *) n=$((n + 1)) ;; esac
	done <"$dev/logcats"
	echo $n
}
check "7: no adb logcat is left" [ "$(logcats)" = 0 ]

# Step 8: the app runs (started from the launcher) when boink installs a new host APK.
a4=$dev/app-4.log a5=$dev/app-5.log a6=$dev/app-6.log
rm -f "$files/dev-state.quit"
"$ADB" -s emulator-5554 shell am start -W -n dev.boink.host/.MainActivity --es boink.dev.build 0 >/dev/null
pid=$$
step 30 "$a4" '^> dev 400000' "8: the app runs before boink dev"
pid=
kept=$(count "$a4" | awk '{ print $2 }')
printf '#!/bin/sh\nfor x; do case $x in -PbuildDir=*) d=${x#-PbuildDir=} ;; esac; done\nmkdir -p "$d/outputs/apk/debug" && echo apk >"$d/outputs/apk/debug/app-debug.apk"\n' >"$w/gradle.sh"
chmod +x "$w/gradle.sh"
# A shell with job control: boink has its own process group, and SIGINT is not ignored.
set -m
log=$w/dev2.log
GRADLE=$w/gradle.sh ZIG=true "$boink" dev --roc="$roc" --max-seconds=400 "$app" >"$log" 2>&1 &
pid=$!
step 300 "$log" 'boink dev: started build 1 on emulator-5554' "8: build 1 starts after the install"
check "8: the running app ended on the quit file" grep -q 'boink dev: the running app ended on the quit file' "$log"
check "8: it ended before the install" [ "$(grep -nE 'the running app ended|adb install -r' "$log" | head -n 1 | grep -c 'running app')" = 1 ]
check "8: the app saved its model" grep -q '\[host\] dev: state saved (with the model)' "$a4"
step 30 "$a5" '^> dev 400000' "8: build 1 runs its steps"
check "8: the count $kept is kept" [ -n "$kept" -a "$(count "$a5" | awk '{ print $1 }')" = "$kept" ]

# Step 9: Ctrl-C in a terminal: SIGINT to the whole process group.
kill -INT -- "-$pid"
code=0
wait "$pid" || code=$?
pid=
check "9: SIGINT ends boink dev (exit 0, was $code)" [ $code -eq 0 ]
check "9: the app ends on the quit file" grep -q 'boink dev: build 1 ended on the quit file' "$log"
check "9: the app exits 0, its model saved" grep -qx 'fake-adb: exit 0' "$a5"
check "9: no adb logcat is left" [ "$(logcats)" = 0 ]

# Step 10: a `kill` of boink alone.
log=$w/dev3.log
"$boink" dev --roc="$roc" --no-host-build --max-seconds=400 "$app" >"$log" 2>&1 &
pid=$!
step 300 "$log" 'boink dev: started build 1 on emulator-5554' "10: build 1 starts"
step 30 "$a6" '^> dev 400000' "10: build 1 runs its steps"
kill -TERM "$pid"
code=0
wait "$pid" || code=$?
pid=
set +m
check "10: SIGTERM ends boink dev (exit 0, was $code)" [ $code -eq 0 ]
check "10: the app ends on the quit file" grep -q 'boink dev: build 1 ended on the quit file' "$log"
check "10: the app exits 0" grep -qx 'fake-adb: exit 0' "$a6"
check "10: no adb logcat is left" [ "$(logcats)" = 0 ]

# Step 11 (GPUREL2): an app that gains core GpuDevice. A fake wgpu-native (WGPU_DIR) and a fake
# Gradle that lists what it got; the sink has no libboink_gpu (the engine's reference is weak).
g=$w/gpu
mkdir -p "$g" "$w/wgpu/x86_64"
cp examples/android/counter/app.roc examples/android/counter/Counter.boink "$g/"
echo wgpu >"$w/wgpu/x86_64/libwgpu_native.so"
echo licenses >"$w/wgpu/THIRD_PARTY_LICENSES.md"
printf '#!/bin/sh\nfor x; do case $x in -PbuildDir=*) d=${x#-PbuildDir=} ;; -PjniLibs=*) j=${x#-PjniLibs=} ;; -PlicenseAssets=*) l=${x#-PlicenseAssets=} ;; esac; done\necho "host: $(cd "$j" && find . -name "*.so" | LC_ALL=C sort | tr "\\n" " ")$(cd "$l" && find . -name "*wgpu*" | tr "\\n" " ")" >>"%s"\nmkdir -p "$d/outputs/apk/debug" && echo apk >"$d/outputs/apk/debug/app-debug.apk"\n' "$w/hosts" >"$w/gradle-gpu.sh"
chmod +x "$w/gradle-gpu.sh"
printf '%s\n' 'start' 'dump' 'dev 400000' >"$w/steps-gpu.txt"
# No `timeout` before boink: it sends the signal below twice, and the second one ends boink at once.
log=$w/dev4.log
rm -f "$files/dev-state" "$files/dev-state.quit"
FAKE_ADB_STEPS=$w/steps-gpu.txt WGPU_DIR=$w/wgpu GRADLE=$w/gradle-gpu.sh ZIG=true \
	"$boink" dev --roc="$roc" --max-seconds=400 "$g/app.roc" >"$log" 2>&1 &
pid=$!
step 300 "$log" 'boink dev: started build 1 on emulator-5554' "11: the counter starts"
check "11: its host has no wgpu-native" [ "$(cat "$w/hosts")" = "host: ./x86_64/libboink_app.so " ]
sleep 1
cp tests/android/gpu_tpl/Groups.boink "$g/"
cp tests/android/gpu_tpl/app.roc "$g/app.roc"
rm "$g/Counter.boink"
step 300 "$log" 'boink dev: started build 2 on emulator-5554' "11: the GPU app builds and starts"
check "11: a new host with wgpu-native and its list" [ "$(tail -n 1 "$w/hosts")" = "host: ./x86_64/libboink_app.so ./x86_64/libwgpu_native.so ./licenses/wgpu-native.md " ]
kill -TERM "$pid"
code=0
wait "$pid" || code=$?
pid=
check "11: boink dev ends (exit 0, was $code)" [ $code -eq 0 ]
finish
