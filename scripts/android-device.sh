#!/bin/sh
# The device run of the Android host (experiments/skip-cross-compile PLAN.md A9), for zig build android-device.
#   scripts/android-device.sh test MODE SERIAL ENGINE_A JNI_A [GPU_A=LIB WGPU_DIR=DIR] NAME=APP_A...
#       MODE emulator (x86_64) or phone (arm64-v8a). For each app: the link of platforms/android/apk.sh
#       and one debug APK (OUT/<name>.apk); then tests/android/device.py runs the checklist on SERIAL.
#   scripts/android-device.sh run MODE SERIAL [--group G | ITEM...]
#       only the checklist, on the APKs of the last test run.
# ANDROID_DEVICE_RELEASE=1: the APKs are release builds (R8, no Probe, debug key) and the run is the smoke
# check tests/android/release_smoke.py (install, start, no JNI or class error in logcat) instead of device.py.
# ANDROID_DEVICE_ONLY (a space list of items) limits the checklist. ANDROID_DEVICE_GROUP (counter, rows,
# tasks-lazy, motion, controls, anim-play, anim-system, anim-moves, nav, sheet, tabs, dialog, socket, images, progress, play, value, phone, gpu, persist, k3 or net; python3 tests/android/device.py --list-groups) runs one group: each group
# fits in 600 s, the whole list does not. The k3 and net items start servers.py on this machine and use
# `adb reverse tcp:8765` (removed at the end). Not in CI: it needs a device.
# routes.apk (examples/android/routes) is for the group nav (tests/android/nav.py, also alone: nav.py SERIAL routes.apk): the system Back of a routed app.
# sheets.apk (examples/android/sheets) is for the group sheet (tests/android/sheets.py, also alone: sheets.py SERIAL sheets.apk): sheets and covers.
# dialog.apk (examples/android/dialog) is for the group dialog (tests/android/dialog.py, also alone: dialog.py SERIAL dialog.apk): dialogs over the stack, sheets and guards.
# socket.apk (tests/android/socket_tpl) is for the group socket (tests/android/websocket.py, also alone: websocket.py SERIAL socket.apk): `pf.WebSocket` with a server here.
# tabs.apk (examples/android/tabs) is for the group tabs (tests/android/tabs.py, also alone: tabs.py SERIAL tabs.apk): tabs, each with its own stack.
# anim.apk (tests/android/anim_tpl) is for the groups anim-play, anim-system and anim-moves (tests/android/anim.py, also alone: anim.py SERIAL anim.apk): the player against the oracle.
# images.apk (tests/android/images) is for the group images (tests/android/images.py, also alone: images.py SERIAL images.apk): remote images, on an emulator.
# progress.apk (tests/android/progress_tpl) is for the group progress (tests/android/progress.py): the element `progress`, its accessibility node and its frames.
# overlay.apk (tests/android/overlay_tpl) is for the group overlay (tests/android/overlay.py): controls over a `gpu-surface`, and touches of two fingers.
# phone.apk (tests/android/phone_tpl) is for the group phone: the share chooser, the clipboard, the haptic log lines and app-state.
# gpu.apk (tests/android/gpu_tpl) is for the group gpu (GPU14): core GpuDevice on Vulkan. Built only with -Dgpu, which
# gives GPU_A (libboink_gpu.a of the ABI) and WGPU_DIR (<abi>/libwgpu_native.so, THIRD_PARTY_LICENSES.md).
# k3.apk (tests/android/k3_tpl) is for the group k3: loads in a template app, 4 requests to the server of net_routes.json.
# play.apk (tests/android/play_tpl) is for the group play (tests/android/play.py): the loops of `play:`, their life and their cost.
# Files: .tmp/android-device/<mode>.
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
export ANDROID_HOME=${ANDROID_HOME:-/opt/android-sdk}
ADB=${ADB:-$ANDROID_HOME/platform-tools/adb}
export ADB

abi() { case $1 in emulator) echo x86_64 ;; phone) echo arm64-v8a ;; *) echo "android-device: MODE is emulator or phone, not $1" >&2; exit 2 ;; esac; }

check() { # MODE SERIAL ITEM...
	mode=$1 serial=$2
	shift 2
	[ "$("$ADB" -s "$serial" get-state 2>/dev/null)" = device ] || { echo "android-device: no device $serial (adb devices)" >&2; exit 1; }
	grp=
	[ -z "${ANDROID_DEVICE_GROUP:-}" ] || grp="--group $ANDROID_DEVICE_GROUP"
	# shellcheck disable=SC2086
	python3 -I tests/android/device.py "$mode" "$serial" "$ROOT/.tmp/android-device/$mode" $grp "$@" ${ANDROID_DEVICE_ONLY:-}
}

case ${1:-} in
test)
	[ $# -ge 6 ] || { echo "usage: $0 test MODE SERIAL ENGINE_A JNI_A NAME=APP_A..." >&2; exit 2; }
	mode=$2 serial=$3 engine=$4 jni=$5
	a=$(abi "$mode")
	out=$ROOT/.tmp/android-device/$mode
	shift 5
	mkdir -p "$out"
	for x in "$@"; do
		name=${x%%=*}
		case $name in
		GPU_A) GPU_A=${x#*=}; continue ;;
		WGPU_DIR) export WGPU_DIR="${x#*=}"; continue ;;
		esac
		echo "[android-device] $name: link $a, assemble"
		# The routed app opens `boinkroutes://` links (the item nav-link).
		if [ "$name" = routes ]; then export URL_SCHEME=boinkroutes; else unset URL_SCHEME; fi
		rm -rf "$out/$name"
		platforms/android/apk.sh link "$a" "$engine" "$jni" "${x#*=}" "$out/$name" "${GPU_A:-}"
		mkdir -p "$out/$name/jni/$a"
		cp "$out/$name/stripped/libboink_app.so" "$out/$name/jni/$a/"
		# GPU14: an app that uses core GpuDevice gets wgpu-native (WGPU_DIR) and its notices.
		platforms/android/apk.sh gpu-lib "$a" "${x#*=}" "$out/$name/jni"
		if [ "${ANDROID_DEVICE_RELEASE:-0}" = 1 ]; then
			BOINK_RELEASE_DEBUG_SIGN=1 platforms/android/apk.sh assemble "$out/$name/jni" "$a" "$out/build" release
			cp "$out/build/outputs/apk/release/app-release.apk" "$out/$name.apk"
		else
			platforms/android/apk.sh assemble "$out/$name/jni" "$a" "$out/build"
			cp "$out/build/outputs/apk/debug/app-debug.apk" "$out/$name.apk"
		fi
	done
	if [ "${ANDROID_DEVICE_RELEASE:-0}" = 1 ]; then
		python3 -I tests/android/release_smoke.py "$serial" "$out"
		exit
	fi
	check "$mode" "$serial"
	;;
run)
	[ $# -ge 3 ] || { echo "usage: $0 run MODE SERIAL [--group G | ITEM...]" >&2; exit 2; }
	abi "$2" > /dev/null
	shift
	check "$@"
	;;
*)
	echo "usage: $0 test MODE SERIAL ENGINE_A JNI_A NAME=APP_A... | run MODE SERIAL [ITEM...]" >&2
	exit 2
	;;
esac
