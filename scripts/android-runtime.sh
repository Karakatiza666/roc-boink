#!/bin/sh
# The Android task runtime (A5): the shared scheduler (platforms/dvui/host/sched.zig with fiber.zig and
# guard.zig) cross-built for both Android ABIs, and its harnesses run on a device or an emulator.
#   scripts/android-runtime.sh build              both ABIs: host library, harness executables, ELF checks
#   scripts/android-runtime.sh run SERIAL ABI     push and run the harnesses on the device (ABI: aarch64, x86_64)
#   scripts/android-runtime.sh tasks SERIAL ABI   the tasks app replay (tests/macos/tasks.steps) on the device
# Needs the NDK (ANDROID_NDK_HOME, default /opt/android-sdk/ndk/27.2.12479018) and adb (ADB).
# `build` skips with a message when there is no NDK, unless ANDROID_RUNTIME_REQUIRED=1.
# Files: .tmp/android-runtime. On the device only /data/local/tmp/a5 is used, and it is removed at the end.
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
ZIG=${ZIG:-$ROOT/tools/zig/zig}
ROC=${ROC:-$ROOT/tools/roc/roc}
NDK=${ANDROID_NDK_HOME:-/opt/android-sdk/ndk/27.2.12479018}
ADB=${ADB:-/opt/android-sdk/platform-tools/adb}
OUT=$ROOT/.tmp/android-runtime
API=28
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
SYSROOT=$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot
DEV=${DEV:-/data/local/tmp/a5}
SCHED=platforms/dvui/host/sched.zig

triple() { echo "$1-linux-android"; }

need_ndk() {
	[ -x "$BIN/clang" ] && return 0
	if [ "${ANDROID_RUNTIME_REQUIRED:-0}" = 1 ]; then echo "android-runtime: no NDK at $NDK" >&2; exit 1; fi
	echo "android-runtime: SKIP, no NDK at $NDK (set ANDROID_NDK_HOME)"
	exit 0
}

# libc file for zig: the NDK sysroot of the ABI.
libc_file() {
	t=$(triple "$1")
	f=$OUT/libc_$1.txt
	cat > "$f" <<EOF
include_dir=$SYSROOT/usr/include
sys_include_dir=$SYSROOT/usr/include
crt_dir=$SYSROOT/usr/lib/$t/$API
msvc_lib_dir=
kernel32_lib_dir=
gcc_dir=$SYSROOT/usr/lib/$t/$API
darwin_sdk_dir=
EOF
	echo "$f"
}

check_elf() { # FILE ABI
	m=$("$BIN/llvm-readelf" -h "$1" | sed -n 's/^ *Machine: *//p')
	case $1:$2 in *:aarch64) want=AArch64 ;; *) want="Advanced Micro Devices X86-64" ;; esac
	case $m in "$want") ;; *) echo "android-runtime: $1: machine '$m', want '$want'" >&2; exit 1 ;; esac
	# Every aarch64 ELF must keep BTI on (fiber.zig has the landing pads).
	if [ "$2" = aarch64 ] && ! "$BIN/llvm-readelf" --notes "$1" | grep -q 'feature: BTI'; then
		echo "android-runtime: $1 has no BTI property" >&2
		exit 1
	fi
}

build_abi() { # ABI
	a=$1
	t=$(triple "$a")
	libc=$(libc_file "$a")
	# x86_64: no `__zig_probe_stack` in the NDK link (A0); fibers have their own guarded stacks.
	nsc=""
	[ "$a" = x86_64 ] && nsc="-fno-stack-check"
	# The host library: the macOS adapter on its Linux test host, with the real scheduler.
	"$ZIG" build-lib -static -OReleaseSafe -lc $nsc -target "$t.$API" --libc "$libc" --name "host-$a" \
		-femit-bin="$OUT/libhost-$a.a" --dep boink_engine --dep sched --dep store --dep anim_spec --dep jobs --dep hostio \
		--dep gpu_api --dep gpu_commands --dep times_api --dep host_frame --dep media_api --dep text_sheet --dep host_tape \
		-Mroot=platforms/macos/engine/linux_host.zig -Mboink_engine=hostlib/engine/root.zig \
		--dep hostio -Msched=$SCHED -Mstore=hostlib/store.zig -Manim_spec=hostlib/anim/spec.zig --dep sched -Mjobs=hostlib/jobs/jobs.zig \
		-Mgpu_api=hostlib/gpu/api.zig -Mgpu_commands=hostlib/gpu/commands.zig -Mtimes_api=hostlib/gpu/times_api.zig -Mhost_frame=hostlib/frame/root.zig \
		-Mmedia_api=hostlib/media/api.zig -Mtext_sheet=platforms/dvui/host/text_sheet.zig -Mhost_tape=hostlib/tape/tape.zig -Mhostio=hostlib/io/root.zig
	"$BIN/llvm-nm" -A "$OUT/libhost-$a.a" 2> /dev/null | grep -q 'abandonTrampoline' || {
		echo "android-runtime: libhost-$a.a has no scheduler (guard.zig)" >&2
		exit 1
	}
	# Harnesses: sched.zig's tests (context switch, guard hit, canary, cancel, watchdog; with fiber.zig and
	# guard.zig) and the ABI test.
	"$ZIG" test --test-no-exec -target "$t.$API" --libc "$libc" -lc --dep hostio -Mroot=$SCHED -Mhostio=hostlib/io/root.zig -femit-bin="$OUT/sched-test-$a"
	"$ZIG" test --test-no-exec -target "$t.$API" --libc "$libc" -lc --dep sched \
		-Mroot=platforms/android/runtime/abi_test.zig --dep hostio -Msched=$SCHED -Mhostio=hostlib/io/root.zig -femit-bin="$OUT/abi-test-$a"
	for f in "$OUT/sched-test-$a" "$OUT/abi-test-$a"; do check_elf "$f" "$a"; done
	echo "android-runtime: $a ok (libhost-$a.a, sched-test-$a, abi-test-$a)"
}

adb_s() { s=$1; shift; "$ADB" -s "$s" "$@"; }

# Run FILE on the device with a time limit; print its output; fail on a non-zero exit.
dev_run() { # SERIAL FILE [ARGS]
	s=$1 f=$2
	shift 2
	adb_s "$s" push "$f" "$DEV/" > /dev/null
	adb_s "$s" shell "cd $DEV && chmod +x $(basename "$f") && timeout -k 3 100 ./$(basename "$f") $*; echo EXIT=\$?" | tr -d '\r' | tee "$OUT/last.txt"
	grep -q '^EXIT=0$' "$OUT/last.txt"
}

dev_clean() { adb_s "$1" shell "rm -rf $DEV" > /dev/null 2>&1 || true; }

run_dev() { # SERIAL ABI
	s=$1 a=$2
	adb_s "$s" shell "mkdir -p $DEV" > /dev/null
	trap 'dev_clean "$s"' EXIT
	dev_run "$s" "$OUT/sched-test-$a"
	dev_run "$s" "$OUT/abi-test-$a"
	echo "android-runtime: harnesses pass on $s ($a)"
}

# The tasks app on the macOS platform with an arm64glibc target added, in a scratch copy: the platform's
# own main.roc is not changed. Prints the app archive path.
tasks_archive() { # ABI
	a=$1
	case $a in aarch64) key=arm64glibc ;; *) key=x64glibc ;; esac
	w=$OUT/tasks-src
	rm -rf "$w"
	mkdir -p "$w/platforms" "$w/examples/macos"
	ln -s "$ROOT/packages" "$w/packages"
	cp -r "$ROOT/platforms/macos" "$w/platforms/macos"
	cp -r "$ROOT/examples/macos/tasks" "$w/examples/macos/tasks"
	if ! grep -q "arm64glibc" "$w/platforms/macos/main.roc"; then
		python3 -I - "$w/platforms/macos/main.roc" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
old = "\t\tx64glibc: {\n\t\t\tinputs: [app],\n\t\t\toutput: Archive,\n\t\t},\n"
assert old in s
open(p, "w").write(s.replace(old, old + old.replace("x64glibc", "arm64glibc")))
PY
	fi
	"$ROOT/zig-out/bin/boink" build --roc="$ROC" --no-cache -j1 --target="$key" --opt=speed \
		--output="$OUT/tasks-$key.a" "$w/examples/macos/tasks/app.roc" >&2
	echo "$OUT/tasks-$key.a"
}

tasks_dev() { # SERIAL ABI
	s=$1 a=$2
	arch=$(tasks_archive "$a" | tail -1)
	"$BIN/$(triple "$a")$API-clang" -pie -o "$OUT/tasks-$a.exe" "$OUT/libhost-$a.a" "$arch" -lm -ldl
	check_elf "$OUT/tasks-$a.exe" "$a"
	adb_s "$s" shell "mkdir -p $DEV" > /dev/null
	trap 'dev_clean "$s"' EXIT
	adb_s "$s" push "$OUT/tasks-$a.exe" tests/macos/tasks.steps "$DEV/" > /dev/null
	set +e
	adb_s "$s" shell "cd $DEV && timeout -k 3 ${TASKS_TIMEOUT:-60} ./tasks-$a.exe tasks.steps > out.txt 2> err.txt; echo EXIT=\$? > code.txt"
	set -e
	adb_s "$s" pull "$DEV/out.txt" "$OUT/tasks-$a.out" > /dev/null
	code=$(adb_s "$s" shell "cat $DEV/code.txt" | tr -d '\r')
	echo "android-runtime: tasks $a on $s: $code"
	[ "$code" = "EXIT=0" ] || exit 1
	diff -u tests/macos/tasks.out "$OUT/tasks-$a.out"
	echo "android-runtime: tasks replay on $s ($a) equals tests/macos/tasks.out"
}

mkdir -p "$OUT"
case ${1:-} in
build)
	need_ndk
	for a in aarch64 x86_64; do build_abi "$a"; done
	;;
run) need_ndk; run_dev "$2" "$3" ;;
tasks) need_ndk; tasks_dev "$2" "$3" ;;
*) echo "usage: $0 build | run SERIAL ABI | tasks SERIAL ABI" >&2; exit 2 ;;
esac
