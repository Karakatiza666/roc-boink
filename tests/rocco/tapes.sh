#!/usr/bin/env bash
# A whole game from one tape on three hosts. Usage: tests/rocco/tapes.sh PART GAME ROC
#
# | PART | Does |
# | --- | --- |
# | web | builds GAME (dots or cove of rocconstein) for the web, plays it in headless Chromium by keys with the load and the menu, writes the tape and plays it in a new browser |
# | dvui | builds GAME on the DVUI spec host and plays the tape of `web` |
# | blitz | builds GAME on the Blitz spec host and plays the tape of `web` |
# | faults | changes one byte in the hash of the last turn: DVUI, built by `dvui`, must refuse the tape |
#
# A replay compares the hash of the command list of every turn, which is made from the state of the
# game, and of every answer. So equal hashes on the three hosts are equal states.
# A tape is made in each run, because any change of what a game asks makes an old tape useless.
#
# Needs scripts/fetch-rocconstein.sh, `zig build host boink plugin-host media-libs`, for dvui
# `zig build -Dgpu dvui-spec-host`, and for blitz the crates (scripts/blitz.sh host-deps).
# Linux x64. The GPU is SwiftShader. Work files: .tmp/rocco-tapes/.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 3 ] || { echo "usage: tests/rocco/tapes.sh web|dvui|blitz|faults dots|cove ROC" >&2; exit 2; }
root=$PWD part=$1 game=$2 roc=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
. scripts/roc-env.sh
case $game in dots | cove) ;; *) echo "tapes: no game $game" >&2; exit 2 ;; esac
pw=$root/tools/playwright/node_modules/playwright/index.mjs
[ -f "$pw" ] || { echo "tapes: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
export PW=$pw PLAYWRIGHT_BROWSERS_PATH=$root/tools/ms-playwright
work=$root/.tmp/rocco-tapes engine=$(cd .tmp/rocconstein && pwd -P)
# A copy of rocconstein: the build writes beside the app, and the copy has the apps of the other hosts.
tree=$work/$game
tape=$work/$game.tape

if [ "$part" = web ]; then
	rm -rf "$tree" "$tape"
	mkdir -p "$tree/examples" "$tree/.tmp"
	(cd "$engine" && git ls-files -z packages plugins scripts tests/save "examples/$game" | tar -c --null -T -) | tar -x -C "$tree"
	ln -s "$root" "$tree/.tmp/roc-boink"
	"$tree/scripts/rocco-adapter.sh"
	# The page of the phone app has elements that these hosts do not have.
	rm -f "$tree/examples/$game"/{Phone.boink,android.roc}
fi
[ -d "$tree/examples/$game" ] || { echo "tapes: run the part web first" >&2; exit 2; }
app=$tree/examples/$game

build() { # APP ARGS...
	(cd "$app" && "$root/zig-out/bin/boink" build --roc="$roc" -j1 --opt=speed "${@:2}" "$1") > "$work/$game-$part.build" 2>&1 ||
		{ tail -n 40 "$work/$game-$part.build" >&2; echo "tapes: $game did not build for $part" >&2; exit 1; }
}

# replay PROGRAM TAPE ASSETS FIRST-STEP: the exit code of the program. Its lines are in $work/GAME-PART.log.
replay() {
	local turns
	turns=$(python3 -I - "$2" <<-'PY'
		# The end record: 131, then the count of the turns.
		import sys
		b = open(sys.argv[1], "rb").read()
		n = next(n for n in range(2, 11) if b[-n] == 131 and all(x & 128 for x in b[1 - n:-1]) and not b[-1] & 128)
		print(sum((x & 127) << 7 * k for k, x in enumerate(b[1 - n:])))
	PY
	)
	[ "$turns" -ge 600 ] || { echo "tapes: the tape has $turns turns, want 600 or more" >&2; return 1; }
	printf 'test "tape of %s"\n%s\nhost tape-play\nhost tape-turns %s\n' "$game" "$4" "$turns" > "$work/$game-$part.lines"
	echo "tapes: $game on $part: $turns turns"
	local icd
	icd=$(ls "$root"/tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/vk_swiftshader_icd.json | tail -n 1)
	rm -rf "$work/$game-$part.data"
	env -u DISPLAY -u WAYLAND_DISPLAY VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-$icd}" XDG_DATA_HOME="$work/$game-$part.data" \
		BOINK_MEDIA_LIB="$root/zig-out/media/x86_64-linux/libboink_media.so" \
		BOINK_GPU_LIB="$root/zig-out/dvui-spec-host/libboink_gpu.so" BOINK_WGPU_LIB="$root/zig-out/dvui-spec-host/libwgpu_native.so" \
		BOINK_TAPE="$2" BOINK_ASSETS="$3" timeout 500 "$1" --boink-spec "$work/$game-$part.lines" > "$work/$game-$part.log" 2>&1
}
must_replay() {
	replay "$@" && grep -q '^ok' "$work/$game-$part.log" || { tail -n 20 "$work/$game-$part.log" | cut -c1-600 >&2; echo "tapes: FAIL: $game on $part is not the game of the tape" >&2; exit 1; }
	echo "tapes: PASS: $game on $part, all hashes equal"
}

case $part in
web)
	build app.roc --target=wasm32
	node=$root/tools/node/bin/node
	[ -x "$node" ] || node=node
	"$node" "$tree/tests/save/tape.mjs" "$root" "$app/dist" "$game" "$tape"
	;;
dvui)
	sed "s/@GAME@/$game/" tests/rocco/dvui-view.sed > "$work/$game.sed"
	sed -E -f "$work/$game.sed" "$app/app.roc" | sed 's#platforms/web/main.roc#platforms/dvui/main.roc#' > "$app/dvui.roc"
	build dvui.roc --target=x64glibc --output="$work/$game-dvui.a"
	tools/zig/zig cc -o "$work/$game-dvui" zig-out/dvui-spec-host/host.o "$work/$game-dvui.a" -lm
	must_replay "$work/$game-dvui" "$tape" "$app/.boink/dvui/assets" "$(printf 'host sim\nhost gpu-surface %s 960 540' "$game")"
	;;
blitz)
	scripts/blitz.sh spec-host > "$work/blitz-host.log" 2>&1 || { tail -n 30 "$work/blitz-host.log" >&2; exit 1; }
	build app.roc --target=x64glibc --output="$work/$game-blitz" --replace-dep ../../.tmp/roc-boink/platforms/web/main.roc ../../.tmp/roc-boink/platforms/blitz/spec.roc
	must_replay "$work/$game-blitz" "$tape" "$app/.boink/app/assets" "wait 1"
	;;
faults)
	python3 -I - "$tape" "$work/$game-bad.tape" <<-'PY'
		import sys
		b = bytearray(open(sys.argv[1], "rb").read())
		n = next(n for n in range(2, 11) if b[-n] == 131 and all(x & 128 for x in b[1 - n:-1]))
		b[-n - 1] ^= 1
		open(sys.argv[2], "wb").write(b)
	PY
	if replay "$work/$game-dvui" "$work/$game-bad.tape" "$app/.boink/dvui/assets" "$(printf 'host sim\nhost gpu-surface %s 960 540' "$game")"; then
		echo "tapes: FAIL: DVUI took a tape with a changed hash" >&2
		exit 1
	fi
	grep -o '^fail .*the command list differs' "$work/$game-$part.log" || { tail -n 20 "$work/$game-$part.log" | cut -c1-600 >&2; echo "tapes: FAIL: another fault than the changed hash" >&2; exit 1; }
	echo "tapes: PASS: a changed hash fails"
	;;
*) echo "tapes: no part $part" >&2; exit 2 ;;
esac
