#!/bin/sh
# The APK of the Android host (experiments/skip-cross-compile PLAN.md A8), for zig build android-apk.
#   scripts/android-apk.sh test ABI ENGINE_A JNI_A APP_A ABI ENGINE_A JNI_A APP_A REAL_JNI_LIB REAL_PERSIST_LIB
#       for each ABI (arm64-v8a, x86_64): NDK clang links the Zig engine, jni.zig and the Roc app
#       archive into libboink_app.so; tests/android/elf_gate.py checks it; the stripped copy goes
#       to the APK. Then Gradle assembleDebug (platforms/android :app), tests/android/apk_check.py,
#       the sizes against tests/android/apk-sizes.txt, and RealEngineTest: jni.zig on the real
#       engine and app (REAL_JNI_LIB, x86_64 glibc) in a JVM, against tests/mobile/parity/counter.
#   scripts/android-apk.sh test none
#       no NDK: SKIP, unless ANDROID_APK_REQUIRED=1.
#   scripts/android-apk.sh link ABI ENGINE_A JNI_A APP_A OUT_DIR
#       the link and the ELF gate of one ABI: OUT_DIR/libboink_app.so (debug info kept) and
#       OUT_DIR/stripped/libboink_app.so.
# Needs the NDK (ANDROID_NDK_HOME), the SDK (ANDROID_HOME: build-tools 36.0.0), Java 21, Gradle.
#       Then the release APK (R8, no Probe, signed with the debug key for the checks) and its checks.
# Files: .tmp/android-apk; the APKs: .tmp/android-host/app/outputs/apk/{debug/app-debug,release/app-release}.apk.
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
export ANDROID_HOME=${ANDROID_HOME:-/opt/android-sdk}
NDK=${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/27.2.12479018}
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
TOOLS=$ANDROID_HOME/build-tools/36.0.0
GRADLE=${GRADLE:-gradle}
OUT=$ROOT/.tmp/android-apk
# minSdk of platforms/android/host/app/build.gradle.kts.
API=29
APK=$ROOT/.tmp/android-host/app/outputs/apk/debug/app-debug.apk
RAPK=$ROOT/.tmp/android-host/app/outputs/apk/release/app-release.apk
SIZES=${APK_SIZES:-$ROOT/tests/android/apk-sizes.txt}

# The link of platforms/android/apk.sh, then the ELF gate of both files.
link() { # ABI ENGINE_A JNI_A APP_A OUT_DIR
	platforms/android/apk.sh link "$@"
	# TODO(bti): drop --nobti when Roc emits BTI, see https://github.com/roc-lang/roc/issues/13939
	nobti=""
	[ "$1" = arm64-v8a ] && nobti=--nobti
	python3 -I tests/android/elf_gate.py "$5/libboink_app.so" "$1" "$NDK" "$API" $nobti --app "$4" --engine "$2"
	python3 -I tests/android/elf_gate.py "$5/stripped/libboink_app.so" "$1" "$NDK" "$API" $nobti --stripped "$ROOT"
}

# The debug APK of the stripped libraries in OUT/jniLibs.
apk() {
	rm -f "$APK"
	echo "[android-apk] Gradle assembleDebug (platforms/android :app, ABIs $1)"
	platforms/android/apk.sh assemble "$OUT/jniLibs" "$1" "$ROOT/.tmp/android-host/app"
	python3 -I tests/android/apk_check.py "$APK" "$OUT/jniLibs" "$TOOLS" "$1"
}

# The release APK: R8 shrinking, signed with the debug key (BOINK_RELEASE_DEBUG_SIGN) for the offline checks only.
rapk() {
	rm -f "$RAPK"
	echo "[android-apk] Gradle assembleRelease (R8; ABIs $1)"
	BOINK_RELEASE_DEBUG_SIGN=1 platforms/android/apk.sh assemble "$OUT/jniLibs" "$1" "$ROOT/.tmp/android-host/app" release
	python3 -I tests/android/apk_check.py "$RAPK" "$OUT/jniLibs" "$TOOLS" "$1" release
}

# Each measured size at most its line in tests/android/apk-sizes.txt (`name bytes`).
sizes() {
	fails=0
	for kv in "$@"; do
		name=${kv%%=*} got=${kv#*=}
		want=$(sed -n "s/^$name \([0-9]*\)$/\1/p" "$SIZES")
		[ -n "$want" ] || { echo "android-apk: no line $name in $SIZES" >&2; fails=1; continue; }
		if [ "$got" -gt "$want" ]; then
			echo "android-apk: $name is $got bytes, over the limit $want of $SIZES" >&2
			fails=1
		else
			echo "[android-apk] size $name: $got bytes (limit $want)"
		fi
	done
	[ $fails = 0 ]
}

case ${1:-} in
link)
	[ $# = 6 ] || { echo "usage: $0 link ABI ENGINE_A JNI_A APP_A OUT_DIR" >&2; exit 2; }
	link "$2" "$3" "$4" "$5" "$6"
	;;
test)
	if [ "${2:-}" = none ] || [ ! -x "$BIN/clang" ] || [ ! -d "$TOOLS" ]; then
		if [ "${ANDROID_APK_REQUIRED:-0}" = 1 ]; then echo "android-apk: no NDK ($NDK) or build-tools ($TOOLS)" >&2; exit 1; fi
		echo "[android-apk] SKIP: no NDK at $NDK or no build-tools at $TOOLS"
		exit 0
	fi
	[ $# = 11 ] || { echo "usage: $0 test ABI ENGINE_A JNI_A APP_A ABI ENGINE_A JNI_A APP_A REAL_JNI_LIB REAL_PERSIST_LIB" >&2; exit 2; }
	shift
	rm -rf "$OUT"
	abis="" measured=""
	while [ $# -gt 2 ]; do
		abi=$1
		echo "[android-apk] link $abi"
		link "$abi" "$2" "$3" "$4" "$OUT/$abi"
		mkdir -p "$OUT/jniLibs/$abi"
		cp "$OUT/$abi/stripped/libboink_app.so" "$OUT/jniLibs/$abi/"
		abis=${abis:+$abis,}$abi
		measured="$measured so-$abi=$(stat -c %s "$OUT/$abi/stripped/libboink_app.so")"
		shift 4
	done
	apk "$abis"
	measured="$measured apk=$(stat -c %s "$APK")"
	rapk "$abis"
	measured="$measured release-apk=$(stat -c %s "$RAPK")"
	# shellcheck disable=SC2086
	sizes $measured
	echo "[android-apk] RealEngineTest: jni.zig on the real engine with counter_tpl and persist_tpl in a JVM"
	xml=$ROOT/.tmp/android-host/core/test-results/test/TEST-dev.boink.host.RealEngineTest.xml
	rm -f "$xml"
	"$GRADLE" --no-daemon -q -p platforms/android/host/core --project-cache-dir "$ROOT/.tmp/android-host/gradle" \
		test --rerun --tests dev.boink.host.RealEngineTest -PjniReal="$(realpath "$1")" -PjniRealPersist="$(realpath "$2")"
	grep -q 'tests="2" skipped="0" failures="0" errors="0"' "$xml" || {
		echo "android-apk: RealEngineTest did not run and pass" >&2
		exit 1
	}
	echo "[android-apk] pass: $APK"
	;;
*)
	echo "usage: $0 test ABI ENGINE_A JNI_A APP_A ABI ENGINE_A JNI_A APP_A REAL_JNI_LIB REAL_PERSIST_LIB | test none | link ABI ENGINE_A JNI_A APP_A OUT_DIR" >&2
	exit 2
	;;
esac
