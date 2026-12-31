#!/usr/bin/env bash
# `boink dev` on a DVUI app with files that a plugin makes, headless as scripts/dev-dvui.sh. The app is
# made in .tmp/dev-dvui-assets/app/ with the plugin tests/plugin/art, which makes packs/yard.pack from
# art/yard/. A task of the app waits for changed files.
#
# | Step | Edit                                    | Want                                                  |
# |------|-----------------------------------------|-------------------------------------------------------|
# | 1    | none                                    | build 1 starts                                        |
# | 2    | other bytes of the source               | no build and no start: the app takes the new file     |
# | 3    | bytes that the plugin refuses           | no build: the app shows the report and goes on        |
# | 4    | good bytes                              | no build: the report goes, and the app takes the file |
# | 5    | refused bytes, then those of step 4     | the same, with no changed file                        |
# | 6    | a file of the app's assets/             | no build: the app takes it                            |
# | 7    | an app with no such task, other bytes   | build 2, then the same program starts again           |
#
# Usage: scripts/dev-dvui-assets.sh ROC [HOST.O] (default zig-out/dvui-dev/host.o). Run after
# `zig build boink dvui-dev-host plugin-host media-libs`. BOINK: another boink. Exit 0 when each check holds.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 1 ] || { echo "usage: scripts/dev-dvui-assets.sh ROC [HOST.O]" >&2; exit 2; }
roc=$(realpath "$1") host=$(realpath "${2:-$root/zig-out/dvui-dev/host.o}")
[ -f "$host" ] || { echo "dev-dvui-assets: no $host (zig build dvui-dev-host)" >&2; exit 2; }
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink} zig=${ZIG:-$root/tools/zig/zig}
export BOINK_MEDIA_LIB=${BOINK_MEDIA_LIB:-$root/zig-out/media/$(uname -m)-linux/libboink_media.so}
[ -f "$BOINK_MEDIA_LIB" ] || { echo "dev-dvui-assets: no $BOINK_MEDIA_LIB (zig build media-libs)" >&2; exit 2; }

w=$root/.tmp/dev-dvui-assets
app=$w/app raw=$w/app/art/yard/1.raw log=$w/dev.log out=$w/app/.boink/app
rm -rf "$w"
mkdir -p "$app/art/yard" "$app/assets"
printf 'yard one' >"$raw"
cat >"$app/Build.roc" <<'R'
app [build] {
	pf: platform "../../../platforms/plugin/main.roc",
	plugin: "../../../packages/plugin/main.roc",
	art: "../../../tests/plugin/art/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import art.Art

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Art.plugin, { prefix: "Art" })] }
R
cat >"$app/app.roc" <<'R'
app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Template
import core.View
import Page

Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
R
cat >"$app/Page.boink" <<'R'
<script lang="roc">
import core.Asset
import core.Ctx
import core.Io

Model : { log : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, ctx| {
	ctx.latest!("files", watch!)
	{ log: "none" }
}

watch! : Io(Model) => Try({}, [Canceled])
watch! = |io|
	match Asset.changed!(io) {
		Ok(paths) => {
			io.write!(|m| { ..m, log: Str.join_with(paths, ", ") })
			watch!(io)
		}
		Err(Canceled) => Err(Canceled)
		Err(_) => Ok({})
	}
</script>

<window title="Files" size="320 200">
	<label>{log}</label>
</window>
R
# An archive gets no assets beside its program (zig/boink/src/media.zig), so the link script copies them.
printf '#!/bin/sh\ncp "$1" "$1.a" && "%s" cc -o "$2" "%s" "$1.a"; c=$?; rm -f "$1.a"\nmkdir -p "$(dirname "$2")/assets"; cp -R "%s/assets/." "$(dirname "$2")/assets/"; exit $c\n' "$zig" "$host" "$out" >"$w/link.sh"
chmod +x "$w/link.sh"
export BOINK_DEV_LINK=$w/link.sh
# The host starts the tasks of the app at `real`.
printf 'real\ndev 400000\n' >"$w/steps.txt"
fails=0
ok() { echo "PASS dev-dvui-assets: $1"; }
bad() { echo "FAIL dev-dvui-assets: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# lines SECONDS COUNT PATTERN NAME: the log has COUNT lines with PATTERN in time.
lines() {
	local end=$((SECONDS + $1))
	until [ "$(grep -cE "$3" "$log")" -ge "$2" ]; do
		[ $SECONDS -lt $end ] && kill -0 "$pid" 2>/dev/null || { bad "$4 (no line $2 with '$3')"; return 1; }
		sleep 0.1
	done
	ok "$4"
}

timeout 700 "$boink" dev --roc="$roc" --max-seconds=600 "$app/app.roc" -- --script "$w/steps.txt" >"$log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null' EXIT
lines 400 1 '^dev start' "1: build 1 starts"
pack=$out/dvui/assets/packs/yard.pack
sleep 2.5

printf 'yard two' >"$raw"
lines 60 1 '\[host\] dev: changed assets 1 taken' "2: the app takes the changed file"
check "2: the file beside the program is the new one" '[ "$(cat "$pack")" = "yard two" ]'

printf 'refused' >"$raw"
lines 60 1 'boink dev: the assets failed in' "3: the plugin refuses the source"
lines 20 1 '\[host\] dev: error shown' "3: the app shows the report"
check "3: the old file stays" '[ "$(cat "$pack")" = "yard two" ]'

printf 'yard six' >"$raw"
lines 60 1 '\[host\] dev: error cleared' "4: the report goes"
lines 20 1 '\[host\] dev: changed assets 2 taken' "4: the app takes the file"

printf 'refused' >"$raw"
lines 60 2 'boink dev: the assets failed in' "5: the plugin refuses the source again"
lines 20 2 '\[host\] dev: error shown' "5: the app shows the report"
printf 'yard six' >"$raw"
lines 60 2 '\[host\] dev: error cleared' "5: the bytes of before clear the report"

echo one >"$app/assets/note.txt"
lines 60 1 '\[host\] dev: changed assets 3 taken' "6: the app takes a file of assets/"
check "6: the file is beside the program" '[ "$(cat "$out/dvui/assets/note.txt")" = one ]'
check "2 to 6: no build and no start" '[ "$(grep -c "^dev start" "$log")" = 1 ] && ! grep -q "build 2" "$log"'

sed -i '/ctx.latest!/d; s/_args, ctx/_args, _ctx/' "$app/Page.boink"
lines 300 2 '^dev start' "7: build 2 starts"
sleep 2.5
printf 'yard ten' >"$raw"
lines 60 1 'no task of the app takes changed assets; the app starts again' "7: no task takes the file"
lines 60 3 '^dev start' "7: the program starts again"
check "7: no build 3" '! grep -q "build 3" "$log"'
check "7: the file beside the program is the new one" '[ "$(cat "$pack")" = "yard ten" ]'
kill "$pid"
wait "$pid" 2>/dev/null
[ $fails -eq 0 ] && echo "dev-dvui-assets: pass" || { echo "dev-dvui-assets: $fails failed (log $log)"; exit 1; }
