#!/bin/sh
# The Kotlin host of Android (experiments/skip-cross-compile PLAN.md A7), for zig build android-batch-replay.
#   scripts/android-host.sh test JNI_LIB   the JVM tests of platforms/android/host/core with the JNI test
#                                          library, then the Compose module (platforms/android :app) compiled
# Needs Java 21 and Gradle (GRADLE, default gradle). The first run downloads the Kotlin, Compose and
# AGP artifacts from Maven Central and Google Maven into ~/.gradle; later runs work offline.
# No Android SDK (ANDROID_HOME, default /opt/android-sdk): the Compose compile is skipped, unless
# ANDROID_HOST_REQUIRED=1. Build files: .tmp/android-host.
set -eu
cd "$(dirname "$0")/.."
ROOT=$PWD
GRADLE=${GRADLE:-gradle}
# No daemon: a capped CI scope ends with its command (set ANDROID_HOST_DAEMON=1 to keep one).
DAEMON=--no-daemon
[ "${ANDROID_HOST_DAEMON:-0}" = 1 ] && DAEMON=--daemon
CACHE=$ROOT/.tmp/android-host/gradle
export ANDROID_HOME=${ANDROID_HOME:-/opt/android-sdk}

case "${1:-}" in
test)
	[ $# = 2 ] || { echo "usage: $0 test JNI_LIB" >&2; exit 2; }
	echo "[android-host] JVM tests (corpus replay, lifecycle, arena, disposal, wire, JNI)"
	LIB=$(realpath "$2")
	"$GRADLE" $DAEMON -q -p platforms/android/host/core --project-cache-dir "$CACHE" test --rerun -PjniLib="$LIB"
	python3 -I - "$ROOT/.tmp/android-host/core/test-results/test" <<'PY'
import glob, re, sys
total = fails = 0
for f in sorted(glob.glob(sys.argv[1] + "/*.xml")):
    m = re.search(r'testsuite name="([^"]+)" tests="(\d+)" skipped="(\d+)" failures="(\d+)" errors="(\d+)"', open(f).read())
    total += int(m.group(2)); fails += int(m.group(4)) + int(m.group(5))
    if int(m.group(3)): sys.exit(f"[android-host] {m.group(1)}: {m.group(3)} skipped tests")
    print(f"[android-host] {m.group(1).split('.')[-1]}: {m.group(2)} tests")
sys.exit(1 if fails or total == 0 else 0)
PY
	if [ ! -d "$ANDROID_HOME/platforms" ]; then
		if [ "${ANDROID_HOST_REQUIRED:-0}" = 1 ]; then echo "android-host: no Android SDK at $ANDROID_HOME" >&2; exit 1; fi
		echo "[android-host] SKIP the Compose module: no Android SDK at $ANDROID_HOME"
		exit 0
	fi
	echo "[android-host] Compose module (platforms/android :app, compileDebugKotlin)"
	# Kotlin's cache out of the source tree (else platforms/android/.kotlin).
	"$GRADLE" $DAEMON -q -p platforms/android --project-cache-dir "$CACHE-app" -Pkotlin.project.persistent.dir="$ROOT/.tmp/android-host/kotlin" :app:compileDebugKotlin
	;;
*)
	echo "usage: $0 test JNI_LIB" >&2
	exit 2
	;;
esac
