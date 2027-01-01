#!/usr/bin/env bash
# `boink dev` on a phone app with files of `assets/`, with no device: the fake adb of
# scripts/dev-android.sh (tests/android/fake_adb.py) or the fake simulator of scripts/dev-ios.sh
# (tests/ios/fake_simctl.py, fake_ios.sh). The app is made in .tmp/dev-ANDROID_OR_IOS-assets/app/ with the
# plugin tests/plugin/art, which makes packs/yard.pack from art/yard/. The app shows the text of
# that file, and reads it again when a task of it gets the changed paths. The plugin tests/plugin/value makes the
# module `Depth` from Depth.val, and the app shows its value too.
#
# Each good source has 8 bytes: the module of the plugin has the length, and another one is a build.
#
# | Step | Edit                              | Want                                                      |
# |------|-----------------------------------|-----------------------------------------------------------|
# | 1    | none                              | the files go to the device before the start; the app reads them |
# | 2    | other bytes of the source         | no build and no start: one file goes, the app shows it    |
# | 3    | bytes that the plugin refuses     | the app shows the report and goes on                      |
# | 4    | good bytes                        | no build: the report goes, and the app shows the file     |
# | 5    | a file of the app's assets/, and  | it goes to the device, and away from it                   |
# |      | away again                        |                                                           |
# | 6    | the text `ask pack`, with no index | the app says which pack file is not on the device         |
# | 7    | Android: a write that fails       | the terminal and the app say so; the next save sends all  |
# | 8    | the text of Depth.val             | no build and no start: the app shows the new value        |
# |      | a value with a fault              | no build: the app shows the file and the line, and keeps the value |
# |      | a good value                      | no build: the report goes, and the app shows the value    |
# | 9    | boink ends, a source changes, and | only the changed file and the empty Depth.rows go: the build has the value |
# |      | boink starts again                |                                                           |
# | 10   | an app with no such task          | after a save the app starts again, with no build. A changed value is a build |
#
# Usage: scripts/dev-mobile-assets.sh android|ios ROC HOST.a. Run after `zig build boink plugin-host
# media-libs`. BOINK: another boink. Exit 0 when each check holds.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
{ [ "${1:-}" = android ] || [ "${1:-}" = ios ]; } && [ $# -eq 3 ] && [ -f "$3" ] || { echo "usage: scripts/dev-mobile-assets.sh android|ios ROC HOST.a" >&2; exit 2; }
mode=$1 roc=$(realpath "$2") host=$(realpath "$3")
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink} zig=${ZIG:-$root/tools/zig/zig}
export BOINK_MEDIA_LIB=${BOINK_MEDIA_LIB:-$root/zig-out/media/$(uname -m)-linux/libboink_media.so}
[ -f "$BOINK_MEDIA_LIB" ] || { echo "dev-mobile-assets: no $BOINK_MEDIA_LIB (zig build media-libs)" >&2; exit 2; }

w=$root/.tmp/dev-$mode-assets
app=$w/app raw=$w/app/art/yard/1.raw log=$w/dev.log dev=$w/device
rm -rf "$w"
mkdir -p "$app/art/yard" "$app/assets" "$dev/data" "$dev/bin"
printf 'yard one' >"$raw"
echo note >"$app/assets/first.txt"
echo 'sand one' >"$app/Depth.val"
cat >"$app/Build.roc" <<'R'
app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
	art: "../../../tests/plugin/art/main.roc",
	value: "../../../tests/plugin/value/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import art.Art
import value.Value

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Art.plugin, { prefix: "Art" }), BoinkPlugin.use(Value.plugin, {})] }
R
sed 's/Counter/Page/g' "examples/$mode/counter/app.roc" >"$app/app.roc"
cat >"$app/Page.boink" <<'R'
<script lang="roc">
import core.Asset
import core.Ctx
import core.Io
import Depth

Model : { text : Str, depth : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.latest!("files", watch!)
	{ text: "none", depth: Depth.built }
}

read! : Io(Model), Str => Str
read! = |io, path|
	match Asset.open!(io, path) {
		Ok(file) => {
			bytes = Asset.bytes!(io, Asset.whole(file)) ?? []
			Asset.close!(io, file)
			Str.from_utf8_lossy(bytes)
		}
		Err(e) => Asset.message(e)
	}

watch! : Io(Model) => Try({}, [Canceled])
watch! = |io| {
	text = read!(io, "packs/yard.pack")
	if text == "ask note" {
		_ = read!(io, "maybe.txt")
	}
	if text == "ask pack" {
		_ = read!(io, "packs.index")
	}
	depth = read!(io, "Depth.rows")
	io.write!(|m| { text, depth: if (depth == "") m.depth else depth })
	match Asset.changed!(io) {
		Ok(_) => watch!(io)
		Err(Canceled) => Err(Canceled)
		Err(_) => Ok({})
	}
}
</script>

<column>
	<text>{text}</text>
	<text>{depth}</text>
</column>
R
printf 'host-parts\nstart\ndev 400000\n' >"$w/steps.txt"
if [ "$mode" = android ]; then
	printf '#!/bin/sh\ncp "$1" "$1.a" && "%s" cc -target x86_64-linux-gnu -o "$2" "%s" "$1.a"; c=$?; rm -f "$1.a"; exit $c\n' "$zig" "$host" >"$w/link.sh"
	printf '#!/bin/sh\nt=$(readlink /proc/$$/fd/1)\ncase $t in *.tmp) ;; *) echo "write in place: $t" >>"$FAKE_ADB_DIR/violations" ;; esac\nexec %s "$@"\n' "$(command -v cat)" >"$dev/bin/cat"
	printf '#!/bin/sh\np=$(head -n 1 "$FAKE_ADB_DIR/pid") && kill -0 "$p" 2>/dev/null && echo "$p"\n' >"$dev/bin/pidof"
	chmod +x "$w/link.sh" "$dev/bin/cat" "$dev/bin/pidof"
	export BOINK_DEV_LINK=$w/link.sh ADB=$root/tests/android/fake_adb.py FAKE_ADB_DIR=$dev FAKE_ADB_STEPS=$w/steps.txt
	unset ANDROID_SERIAL
	files() { echo "$dev/data/files/boink-dev"; }
else
	export XCRUN=$root/tests/ios/fake_simctl.py IOS_SH=$root/tests/ios/fake_ios.sh FAKE_SIM_DIR=$dev FAKE_SIM_STEPS=$w/steps.txt \
		FAKE_ROC=$roc FAKE_ZIG=$zig FAKE_HOST_A=$host FAKE_APP=$app/app.roc
	files() { echo "$dev/containers/$(cat "$dev/container")/Library/boink-dev"; }
fi
fails=0 pid=
ok() { echo "PASS dev-$mode-assets: $1"; }
bad() { echo "FAIL dev-$mode-assets: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# lines SECONDS COUNT FILE PATTERN NAME: the file has COUNT lines with PATTERN in time.
lines() {
	local end=$((SECONDS + $1))
	until [ "$(cat "$3" 2>/dev/null | grep -cE "$4")" -ge "$2" ]; do
		[ $SECONDS -lt $end ] && kill -0 "$pid" 2>/dev/null || { bad "$5 (no line $2 with '$4')"; return 1; }
		sleep 0.1
	done
	ok "$5"
}
start() { "$boink" dev --host=$mode --roc="$roc" --no-host-build --max-seconds=900 "$app/app.roc" >"$log" 2>&1 & pid=$!; }
stop() { kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; pid=; }
cleanup() {
	[ -n "$pid" ] && kill "$pid" 2>/dev/null
	[ -f "$dev/logcats" ] && while read -r p; do kill -KILL "$p" 2>/dev/null; done <"$dev/logcats"
	[ -f "$dev/pids" ] && while read -r p; do kill -KILL -- "-$p" 2>/dev/null || kill -KILL "$p" 2>/dev/null; done <"$dev/pids"
}
trap cleanup EXIT
a1=$dev/app-1.log a2=$dev/app-2.log a4=$dev/app-4.log

start
lines 500 1 "$log" 'started build 1' "1: build 1 starts"
check "1: three files went first" 'grep -q "boink dev: 3 files of assets/" "$log"'
lines 30 1 "$a1" '"yard one"' "1: the app reads the pack"
lines 30 1 "$a1" '"sand one"' "1: the app has the value of the build"
sleep 1.5

printf 'yard two' >"$raw"
lines 60 1 "$log" '1 file of assets/ .*; the app has them' "2: one file goes, and the app has it"
lines 20 1 "$a1" '"yard two"' "2: the app shows the new file"

printf 'refused' >"$raw"
lines 60 1 "$log" 'boink dev: the assets failed in' "3: the plugin refuses the source"
lines 20 1 "$a1" '^dev error \[.' "3: the app shows the report"
check "3: the old file stays" '[ "$(cat "$(files)/dev-files/packs/yard.pack")" = "yard two" ]'

printf 'yard six' >"$raw"
lines 60 1 "$a1" '"yard six"' "4: the app shows the good file"
lines 20 1 "$a1" '^dev error \[\]' "4: the report goes"

echo two >"$app/assets/second.txt"
lines 60 3 "$log" 'files? of assets/ .*; the app has them' "5: a file of assets/ goes to the device"
check "5: it is there" '[ "$(cat "$(files)/dev-files/second.txt")" = two ]'
rm "$app/assets/second.txt"
lines 60 1 "$log" ' 0 files of assets/ .* 1 removed' "5: the file goes away"
check "5: it is not there" '[ ! -e "$(files)/dev-files/second.txt" ] && [ -e "$(files)/dev-files/first.txt" ]'

printf 'ask note' >"$raw"
lines 60 1 "$a1" 'no file maybe.txt in the assets on this device' "6: a missing file is in the log"
sleep 0.5
check "6: it is not on the screen" '! grep -q "^dev error .The pack file" "$a1"'
printf 'ask pack' >"$raw"
lines 60 1 "$a1" '^dev error \[The pack file packs.index is not on this device' "6: a missing file of the packs is on the screen"
printf 'yard ten' >"$raw"
lines 60 2 "$a1" '^dev error \[\]' "6: the next change takes it away"

if [ "$mode" = android ]; then
	: >"$dev/fail-files"
	printf 'yard bad' >"$raw"
	lines 60 1 "$log" 'cannot write the files of assets/ on .*: tar: write error' "7: the terminal says that the write failed"
	lines 20 1 "$a1" '^dev error \[The files of assets/ are not on this device' "7: the app says it too"
	printf 'yard new' >"$raw"
	lines 60 1 "$log" ' 3 files of assets/ .*; the app has them' "7: the next save sends all files"
	lines 20 1 "$a1" '"yard new"' "7: the app shows the new file"
	lines 20 3 "$a1" '^dev error \[\]' "7: the report goes"
fi

gone=$(grep -c '^dev error \[\]' "$a1")
echo 'sand two' >"$app/Depth.val"
lines 60 1 "$log" 'values with no build in' "8: a changed value needs no build"
lines 20 1 "$a1" '"sand two"' "8: the app shows the new value"
echo 'bad sand' >"$app/Depth.val"
lines 60 1 "$log" '^Depth.val:1: the text \(line 1\) is bad' "8: a value with a fault is told with its file and line"
lines 20 1 "$a1" '^(dev error \[)?Depth.val:1: the text ' "8: the app shows the report"
check "8: the old value stays" '[ "$(cat "$(files)/dev-files/Depth.rows")" = "sand two" ] && ! grep -q "bad sand" "$a1"'
echo 'sand six' >"$app/Depth.val"
lines 60 1 "$a1" '"sand six"' "8: the app shows the good value"
lines 20 $((gone + 1)) "$a1" '^dev error \[\]' "8: the report goes"
check "2 to 8: no build and no start" '! grep -q "build 2" "$log" && [ ! -e "$a2" ]'

stop
printf 'yard end' >"$raw"
log=$w/dev2.log
start
lines 500 1 "$a2" '"yard end"' "9: the app of a new session reads the new file"
lines 20 1 "$a2" '"sand six"' "9: and the value"
check "9: only the changed files went" 'grep -q "boink dev: 2 files of assets/" "$log"'
sleep 1.5

sed -i '/ctx.latest!/d; s/_args, ctx/_args, _ctx/' "$app/Page.boink"
lines 300 1 "$log" 'started build 2' "10: build 2 starts"
sleep 1.5
printf 'yard fin' >"$raw"
lines 60 1 "$log" 'no task of the app takes changed assets; the app starts again' "10: no task takes the file"
lines 60 1 "$a4" '^> dev' "10: the app starts again"
check "10: no build 3" '! grep -q "build 3" "$log"'
check "10: the file on the device is the new one" '[ "$(cat "$(files)/dev-files/packs/yard.pack")" = "yard fin" ]'
echo 'sand end' >"$app/Depth.val"
lines 60 1 "$log" 'no task of the app takes the changed values: a build' "10: no task takes the value"
lines 300 1 "$log" 'started build 3' "10: and it is a build"
stop
check "no refused and no unknown call" '[ ! -f "$dev/violations" ] || { cat "$dev/violations"; false; }'
[ $fails -eq 0 ] && echo "dev-$mode-assets: pass" || { echo "dev-$mode-assets: $fails failed (files in $w)"; exit 1; }
