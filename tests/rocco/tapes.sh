#!/usr/bin/env bash
# A whole game from one tape on three hosts. Usage: tests/rocco/tapes.sh PART GAME ROC
#
# | PART | Does |
# | --- | --- |
# | web | builds GAME (dots, cove, banners or prophunt3d of rocconstein) for the web, plays it in headless Chromium by keys with the load and the menu, writes the tape and plays it in a new browser |
# | dvui | builds GAME on the DVUI spec host and plays the tape of `web` |
# | blitz | builds GAME on the Blitz spec host and plays the tape of `web` |
# | faults | changes one byte in the hash of the last turn: DVUI, built by `dvui`, must refuse the tape |
#
# A replay compares the hash of the command list of every turn, which is made from the state of the
# game, and of every answer. So equal hashes on the three hosts are equal states.
# A tape is made in each run, because any change of what a game asks makes an old tape useless.
#
# In banners and prophunt3d the tape also begins the war, chooses and sends a squad, or joins the room of
# another player and walks. Each host clicks in its own page at the turns of the recording, and
# tests/save/seen.mjs of rocconstein looks at its pictures: the units are where the state has them. The
# last part of `dvui` and `blitz` starts such a game with no tape: a real load gives a picture too.
#
# Needs scripts/fetch-rocconstein.sh, `zig build host boink plugin-host media-libs`, for dvui
# `zig build -Dgpu dvui-spec-host`, and for blitz the crates (scripts/blitz.sh host-deps).
# Linux x64. The GPU is SwiftShader. Work files: .tmp/rocco-tapes/.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 3 ] || { echo "usage: tests/rocco/tapes.sh web|dvui|blitz|faults dots|cove|banners|prophunt3d ROC" >&2; exit 2; }
root=$PWD part=$1 game=$2 roc=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
. scripts/roc-env.sh
case $game in dots | cove | banners) canvas=$game ;; prophunt3d) canvas=hunt ;; *) echo "tapes: no game $game" >&2; exit 2 ;; esac
pw=$root/tools/playwright/node_modules/playwright/index.mjs
[ -f "$pw" ] || { echo "tapes: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
export PW=$pw PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright
work=$root/.tmp/rocco-tapes engine=$(cd .tmp/rocconstein && pwd -P)
# The rocconstein of the pin can be older than the tapes with clicks.
case $game in banners | prophunt3d)
	[ -f "$engine/tests/$game/tape/Seen.roc" ] || { echo "tapes: skipped (not passed): the rocconstein of the pin has no tests/$game/tape"; exit 0; } ;;
esac
# A copy of rocconstein: the build writes beside the app, and the copy has the apps of the other hosts.
tree=$work/$game
tape=$work/$game.tape

if [ "$part" = web ]; then
	rm -rf "$tree" "$tape"
	mkdir -p "$tree/examples" "$tree/.tmp"
	(cd "$engine" && git ls-files -z packages plugins scripts tests/save relay "tests/$game" "examples/$game" | tar -c --null -T -) | tar -x -C "$tree"
	ln -s "$root" "$tree/.tmp/roc-boink"
	"$tree/scripts/rocco-adapter.sh"
	# The page of the phone app has elements that these hosts do not have.
	rm -f "$tree/examples/$game"/{Phone.boink,android.roc,PhoneBattle.boink,android_battle.roc}
	# The app also says where the state has its units, and can hide them.
	if [ -d "$tree/tests/$game/tape" ]; then
		cp "$tree/tests/$game/tape/Seen.roc" "$tree/examples/$game/"
		for f in app.roc dvui.roc Page.boink; do
			change=$tree/tests/$game/tape/$(echo "${f%.*}" | tr P p).sed
			if [ -f "$change" ]; then sed -E -i -f "$change" "$tree/examples/$game/$f"; fi
		done
	fi
fi
[ -d "$tree/examples/$game" ] || { echo "tapes: run the part web first" >&2; exit 2; }
app=$tree/examples/$game

build() { # APP ARGS...
	(cd "$app" && "$root/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed "${@:2}" "$1") > "$work/$game-$part.build" 2>&1 ||
		{ tail -n 40 "$work/$game-$part.build" >&2; echo "tapes: $game did not build for $part" >&2; exit 1; }
}

# Whether GAME has a tape with clicks and pictures.
looks() { [ "$game" = banners ] || [ "$game" = prophunt3d ]; }

# The steps of a tape with clicks: each click and picture at its turn. PICTURE is the step that saves one.
act_steps() { # PICTURE
	python3 -I - "$tape.acts" "$work/$game-$part.pictures" "$1" <<-'PY'
		import json, sys
		for line in open(sys.argv[1]):
		    act = json.loads(line)
		    print(f"host tape-to {act['turn']}")
		    print(f'click css "{act["click"]}"' if "click" in act else sys.argv[3].replace("FILE", f"{sys.argv[2]}/{act['picture']}"))
	PY
}

# run_spec PROGRAM ASSETS [NAME=VALUE...]: the steps in $work/GAME-PART.lines.
run_spec() {
	local icd
	icd=$(ls "$root"/tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/vk_swiftshader_icd.json | tail -n 1)
	rm -rf "$work/$game-$part.data"
	env -u DISPLAY -u WAYLAND_DISPLAY VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-$icd}" XDG_DATA_HOME="$work/$game-$part.data" \
		BOINK_MEDIA_LIB="$root/zig-out/media/x86_64-linux/libboink_media.so" \
		BOINK_GPU_LIB="$root/zig-out/dvui-spec-host/libboink_gpu.so" BOINK_WGPU_LIB="$root/zig-out/dvui-spec-host/libwgpu_native.so" \
		BOINK_ASSETS="$2" "${@:3}" timeout 500 "$1" --boink-spec "$work/$game-$part.lines" > "$work/$game-$part.log" 2>&1
}

# look FOLDER: the pictures of a replay.
look() {
	"$node" "$tree/tests/save/seen.mjs" "$tape.acts" "$1" || { echo "tapes: FAIL: the pictures of $game on $part" >&2; exit 1; }
}

# look_with_no_tape PROGRAM ASSETS FIRST-STEP WAIT PICTURE: the load of this host, a click that starts the
# game, and a picture. A tape has the answers of the load, so it does not show a load that fails. FILE in
# WAIT is a picture that nobody looks at.
look_with_no_tape() {
	local begin='#begin' picture=$work/$game-$part.pictures/start wait=${4//FILE/$work/$game-$part.pictures/wait}
	[ "$game" = banners ] || begin='#alone'
	printf 'test "start of %s"\n%s\n%s\nclick css "%s"\n%s\n%s\n' "$game" "$3" "$wait" "$begin" "$wait" "${5//FILE/$picture}" > "$work/$game-$part.lines"
	run_spec "$1" "$2" && grep -q '^ok' "$work/$game-$part.log" && "$node" "$tree/tests/save/seen.mjs" one "$(ls "$picture".*)" ||
		{ tail -n 20 "$work/$game-$part.log" | cut -c1-600 >&2; echo "tapes: FAIL: the start of $game on $part" >&2; exit 1; }
}

# replay PROGRAM TAPE ASSETS FIRST-STEP [PICTURE]: the exit code of the program. Its lines are in $work/GAME-PART.log.
replay() {
	local turns least
	turns=$(python3 -I - "$2" <<-'PY'
		# The end record: 131, then the count of the turns.
		import sys
		b = open(sys.argv[1], "rb").read()
		n = next(n for n in range(2, 11) if b[-n] == 131 and all(x & 128 for x in b[1 - n:-1]) and not b[-1] & 128)
		print(sum((x & 127) << 7 * k for k, x in enumerate(b[1 - n:])))
	PY
	)
	least=600
	if looks; then least=80; fi
	[ "$turns" -ge "$least" ] || { echo "tapes: the tape has $turns turns, want $least or more" >&2; return 1; }
	rm -rf "$work/$game-$part.pictures"
	mkdir -p "$work/$game-$part.pictures"
	{
		printf 'test "tape of %s"\n%s\n' "$game" "$4"
		[ -z "${5:-}" ] || act_steps "$5"
		printf 'host tape-play\nhost tape-turns %s\n' "$turns"
	} > "$work/$game-$part.lines"
	echo "tapes: $game on $part: $turns turns"
	run_spec "$1" "$3" BOINK_TAPE="$2"
}
must_replay() {
	replay "$@" && grep -q '^ok' "$work/$game-$part.log" || { tail -n 20 "$work/$game-$part.log" | cut -c1-600 >&2; echo "tapes: FAIL: $game on $part is not the game of the tape" >&2; exit 1; }
	echo "tapes: PASS: $game on $part, all hashes equal"
}

node=$root/tools/node/bin/node
[ -x "$node" ] || node=node
# The surface has the size of the canvas of the recording.
size="960 540"
if [ "$part" != web ] && looks; then size=$(sed -n 2p "$tape.web/empty.ppm"); fi
steps=$(printf 'host sim\nhost gpu-surface %s %s' "$canvas" "$size")
case $part in
web)
	build app.roc --target=wasm32
	if [ "$game" = prophunt3d ]; then
		(cd "$tree" && ZIG=$root/tools/zig/zig relay/build.sh "$work/relay")
		export RELAY=$work/relay/relay
	fi
	"$node" "$tree/tests/save/tape.mjs" "$root" "$app/dist" "$game" "$tape"
	if looks; then look "$tape.web"; fi
	;;
dvui)
	# dots and cove have no page for DVUI.
	looks || sed "s/@GAME@/$game/" tests/rocco/dvui-view.sed > "$work/$game.sed"
	looks || sed -E -f "$work/$game.sed" "$app/app.roc" | sed 's#platforms/web/main.roc#platforms/dvui/main.roc#' > "$app/dvui.roc"
	build dvui.roc --target=x64glibc --output="$work/$game-dvui.a"
	tools/zig/zig cc -o "$work/$game-dvui" zig-out/dvui-spec-host/host.o "$work/$game-dvui.a" -lm
	save="host picture-save $canvas FILE.ppm"
	looks || save=
	must_replay "$work/$game-dvui" "$tape" "$app/.boink/dvui/assets" "$steps" "$save"
	if looks; then
		look "$work/$game-dvui.pictures"
		# `await-work` does not wait until a frame is drawn, and a picture does: 60 frames in parts of 20, or
		# the last picture waits for all of them.
		look_with_no_tape "$work/$game-dvui" "$app/.boink/dvui/assets" "$steps" "$(for k in 1 2 3; do yes $'host advance 32\nhost await-work' | head -n 40; echo "$save"; done)" "$save"
	fi
	;;
blitz)
	scripts/blitz.sh spec-host > "$work/blitz-host.log" 2>&1 || { tail -n 30 "$work/blitz-host.log" >&2; exit 1; }
	build app.roc --target=x64glibc --output="$work/$game-blitz" --replace-dep ../../.tmp/roc-boink/platforms/web/main.roc ../../.tmp/roc-boink/platforms/blitz/spec.roc
	save="host surface-png canvas FILE.png" first=$(printf 'size 1000 760\nwait 1')
	looks || save= first="wait 1"
	must_replay "$work/$game-blitz" "$tape" "$app/.boink/app/assets" "$first" "$save"
	if looks; then
		look "$work/$game-blitz.pictures"
		look_with_no_tape "$work/$game-blitz" "$app/.boink/app/assets" "$first" "wait 5000" "$save"
	fi
	;;
faults)
	python3 -I - "$tape" "$work/$game-bad.tape" <<-'PY'
		import sys
		b = bytearray(open(sys.argv[1], "rb").read())
		n = next(n for n in range(2, 11) if b[-n] == 131 and all(x & 128 for x in b[1 - n:-1]))
		b[-n - 1] ^= 1
		open(sys.argv[2], "wb").write(b)
	PY
	if replay "$work/$game-dvui" "$work/$game-bad.tape" "$app/.boink/dvui/assets" "$steps"; then
		echo "tapes: FAIL: DVUI took a tape with a changed hash" >&2
		exit 1
	fi
	grep -o '^fail .*the command list differs' "$work/$game-$part.log" || { tail -n 20 "$work/$game-$part.log" | cut -c1-600 >&2; echo "tapes: FAIL: another fault than the changed hash" >&2; exit 1; }
	echo "tapes: PASS: a changed hash fails"
	;;
*) echo "tapes: no part $part" >&2; exit 2 ;;
esac
