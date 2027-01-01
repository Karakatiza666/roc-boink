#!/usr/bin/env bash
# One tape on three hosts, with an app of this repository. Usage: tests/spec/tape_hosts.sh PART ROC
#
# | PART | Does |
# | --- | --- |
# | web | records 600 turns of tests/spec/tape.roc in headless Chromium (tests/spec/specs/tape.scm) |
# | dvui | plays this tape on the DVUI spec host (tests/spec/tape_dvui.roc). A copy with one changed byte in the hash of the last turn must fail |
# | blitz | the same on the Blitz spec host |
#
# A replay compares the hash of the command list of every turn, so equal hashes are equal states.
# Needs `zig build host boink`, for dvui `zig build -Dgpu dvui-spec-host`, and for blitz the crates
# (scripts/blitz.sh host-deps). Linux x64. Work files: .tmp/tape-hosts/.
set -euo pipefail
cd "$(dirname "$0")/../.."
[ $# = 2 ] || { echo "usage: tests/spec/tape_hosts.sh web|dvui|blitz ROC" >&2; exit 2; }
root=$PWD part=$1 roc=$(cd "$(dirname "$2")" && pwd)/$(basename "$2")
. scripts/roc-env.sh
work=$root/.tmp/tape-hosts
mkdir -p "$work"
turns=600

build() { # APP ARGS...
	zig-out/bin/boink build --roc="$roc" --opt=speed "${@:2}" "$1" > "$work/$part.build" 2>&1 ||
		{ tail -n 40 "$work/$part.build" >&2; echo "tape hosts: no build for $part" >&2; exit 1; }
}

# replay TAPE FIRST-STEP: the exit code of the program. Its lines are in $work/PART.log.
replay() {
	local icd
	icd=$(ls tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/vk_swiftshader_icd.json 2> /dev/null | tail -n 1)
	printf 'test "a tape of the browser"\n%s\nhost tape-play\nhost tape-turns %s\n' "$2" "$turns" > "$work/$part.lines"
	env -u DISPLAY -u WAYLAND_DISPLAY VK_ICD_FILENAMES="${VK_ICD_FILENAMES:-$icd}" XDG_DATA_HOME="$work/$part.data" BOINK_TAPE="$1" \
		BOINK_GPU_LIB="$root/zig-out/dvui-spec-host/libboink_gpu.so" BOINK_WGPU_LIB="$root/zig-out/dvui-spec-host/libwgpu_native.so" \
		timeout 300 "$work/tape-$part" --boink-spec "$work/$part.lines" > "$work/$part.log" 2>&1
}

check() { # FIRST-STEP
	replay "$work/web.tape" "$1" && grep -q '^ok' "$work/$part.log" ||
		{ tail -n 20 "$work/$part.log" | cut -c1-600 >&2; echo "tape hosts: FAIL: $part does not play the tape of the browser" >&2; exit 1; }
	echo "tape hosts: PASS: $part, the hashes of $turns turns are equal"
	# The end: the hash of the last turn, the record 130 (a handler of the page ran), then 131 with the count 600 in 2 bytes.
	python3 -I -c 'import sys; b = bytearray(open(sys.argv[1], "rb").read()); assert b[-4:] == bytes([130, 131, 216, 4]); b[-5] ^= 1; open(sys.argv[2], "wb").write(b)' "$work/web.tape" "$work/bad.tape"
	if replay "$work/bad.tape" "$1"; then
		echo "tape hosts: FAIL: $part took a tape with a changed hash" >&2
		exit 1
	fi
	grep -q '^fail .*the command list differs' "$work/$part.log" ||
		{ tail -n 20 "$work/$part.log" | cut -c1-600 >&2; echo "tape hosts: FAIL: $part has another fault than the changed hash" >&2; exit 1; }
	echo "tape hosts: PASS: $part refuses a changed hash"
}

[ "$part" = web ] || [ -s "$work/web.tape" ] || { echo "tape hosts: run the part web first" >&2; exit 2; }
case $part in
web)
	[ -f tools/playwright/node_modules/playwright/index.mjs ] || { echo "tape hosts: skipped (not passed): no Playwright (scripts/fetch-tools.sh)"; exit 0; }
	export PATH="$root/tools/playwright/node_modules/.bin:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
	rm -f .tmp/tape.tape "$work/web.tape"
	mkdir -p build/tape-hosts
	scripts/roc-build-app.sh "$roc" speed tests/spec/tape.roc build/tape-hosts/tape.wasm > "$work/web.build" 2>&1 || { cat "$work/web.build" >&2; exit 1; }
	scripts/spec-web.sh "$roc" speed "${PORT:-8957}" --serve-dir build/tape-hosts tests/spec/specs/tape.scm
	cp .tmp/tape.tape "$work/web.tape"
	echo "tape hosts: PASS: web, a tape of $(stat -c %s "$work/web.tape") bytes"
	;;
dvui)
	build tests/spec/tape_dvui.roc --target=x64glibc --output="$work/tape-dvui.a"
	tools/zig/zig cc -o "$work/tape-dvui" zig-out/dvui-spec-host/host.o "$work/tape-dvui.a" -lm
	check "$(printf 'host sim\nhost gpu-surface board 200 100')"
	;;
blitz)
	scripts/blitz.sh spec-host > "$work/blitz-host.log" 2>&1 || { tail -n 30 "$work/blitz-host.log" >&2; exit 1; }
	build tests/spec/tape.roc --target=x64glibc --output="$work/tape-blitz" --replace-dep ./platforms/web/main.roc ./platforms/blitz/spec.roc
	check "wait 1"
	;;
*) echo "tape hosts: no part $part" >&2; exit 2 ;;
esac
