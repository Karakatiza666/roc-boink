#!/bin/sh
# The final link and the APK of an Android app (experiments/skip-cross-compile PLAN.md A8). In the
# roc-boink-android bundle this file is android/apk.sh, next to lib/<abi>/ (the engine and jni.zig).
#   apk.sh link ABI ENGINE_A JNI_A APP_A OUT_DIR
#       NDK clang: OUT_DIR/libboink_app.so (debug info kept) and OUT_DIR/stripped/libboink_app.so
#   apk.sh assemble JNI_DIR ABIS BUILD_DIR [release]
#       Gradle assembleDebug of the host (JNI_DIR/<abi>/libboink_app.so, ABIS a comma list):
#       BUILD_DIR/outputs/apk/debug/app-debug.apk. Every APK has assets/licenses/ (bionic notice). With release: assembleRelease (R8, no Probe),
#       BUILD_DIR/outputs/apk/release/app-release.apk signed with the debug key when
#       BOINK_RELEASE_DEBUG_SIGN=1, else app-release-unsigned.apk (sign it with your own key).
#       With URL_SCHEME=NAME (`assemble` and `apk`): the app opens `NAME://...` links (NAME is a
#       lower-case letter, then letters, digits, `+`, `-`, `.`; not http or https).
#   apk.sh apk OUT_DIR ABI=APP_A...
#       (the bundle) link each app archive (`boink build --target=arm64glibc|x64glibc`) with
#       lib/<abi>/, then assemble: OUT_DIR/app-debug.apk
# ABI: arm64-v8a or x86_64. Needs the NDK (ANDROID_NDK_HOME), the SDK (ANDROID_HOME), Java 21, Gradle.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
export ANDROID_HOME=${ANDROID_HOME:-/opt/android-sdk}
NDK=${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/27.2.12479018}
BIN=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
GRADLE=${GRADLE:-gradle}
# minSdk of host/app/build.gradle.kts.
API=29

triple() { case $1 in arm64-v8a) echo aarch64-linux-android ;; x86_64) echo x86_64-linux-android ;; *) echo "apk.sh: unknown ABI $1" >&2; exit 2 ;; esac; }

# One-way NEEDED (bionic only), no undefined name (-z defs), no text relocation, 16 KiB pages,
# JNI_OnLoad the only export (engine/libboink_app.map), unreached code dropped (A0-REPORT.md).
link() { # ABI ENGINE_A JNI_A APP_A OUT_DIR
	mkdir -p "$5/stripped"
	"$BIN/$(triple "$1")$API-clang" -shared -o "$5/libboink_app.so" -Wl,-soname,libboink_app.so \
		-Wl,-z,defs -Wl,-z,text -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 \
		-Wl,--gc-sections -Wl,--version-script="$HERE/engine/libboink_app.map" -Wl,-u,JNI_OnLoad \
		-Wl,--start-group "$3" "$2" "$4" -Wl,--end-group -llog -lm -ldl
	"$BIN/llvm-strip" --strip-all -o "$5/stripped/libboink_app.so" "$5/libboink_app.so"
}

# The notices every APK carries as assets/licenses/ (bionic crt BSD-2-Clause, Apache-2.0 of AndroidX); repo or bundle layout.
notices() { # BUILD_DIR: prints the asset root
	d=$1/license-assets/licenses
	rm -rf "$1/license-assets"
	mkdir -p "$d"
	for r in "$HERE/../.." "$HERE/.."; do [ -f "$r/licenses/android-ndk/bionic-crt-BSD-2-Clause.txt" ] && break; done || true
	cp "$r/licenses/android-ndk/bionic-crt-BSD-2-Clause.txt" "$d/" || { echo "apk.sh: no licenses/android-ndk/bionic-crt-BSD-2-Clause.txt" >&2; exit 2; }
	for a in "$HERE/LICENSE-APACHE" "$HERE/../LICENSE-APACHE"; do [ -f "$a" ] && break; done || true
	cp "$a" "$d/apache-2.0-androidx.txt" || { echo "apk.sh: no LICENSE-APACHE" >&2; exit 2; }
	echo "$1/license-assets"
}

# The manifest that adds the intent filter of URL_SCHEME to the activity, in BUILD_DIR: prints its path.
link_manifest() { # BUILD_DIR
	case $URL_SCHEME in
	http | https | [!a-z]* | *[!a-z0-9+.-]*) echo "apk.sh: URL_SCHEME=$URL_SCHEME: a lower-case letter, then a-z, 0-9, + - . (not http or https)" >&2; exit 2 ;;
	esac
	cat > "$1/link-manifest.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application>
    <activity android:name="dev.boink.host.MainActivity">
      <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="$URL_SCHEME" />
      </intent-filter>
    </activity>
  </application>
</manifest>
XML
	echo "$(cd "$1" && pwd)/link-manifest.xml"
}

assemble() { # JNI_DIR ABIS BUILD_DIR [release]
	task=:app:assembleDebug sign="" links=""
	mkdir -p "$3"
	lic=$(notices "$3")
	if [ -n "${URL_SCHEME:-}" ]; then
		links=$(link_manifest "$3")
		links=-PlinkManifest=$links
	fi
	if [ "${4:-}" = release ]; then
		task=:app:assembleRelease
		[ "${BOINK_RELEASE_DEBUG_SIGN:-0}" = 1 ] && sign=-PreleaseDebugSign=1
	fi
	# shellcheck disable=SC2086
	"$GRADLE" --no-daemon -q -p "$HERE" --project-cache-dir "$3/gradle" \
		-PjniLibs="$1" -PlicenseAssets="$lic" -Pabis="$2" -PbuildDir="$3" -Pkotlin.project.persistent.dir="$3/kotlin" $sign $links $task
}

case ${1:-} in
link) [ $# = 6 ] || { echo "usage: $0 link ABI ENGINE_A JNI_A APP_A OUT_DIR" >&2; exit 2; }; link "$2" "$3" "$4" "$5" "$6" ;;
assemble) [ $# = 4 ] || [ "${5:-}" = release ] || { echo "usage: $0 assemble JNI_DIR ABIS BUILD_DIR [release]" >&2; exit 2; }; assemble "$2" "$3" "$4" "${5:-}" ;;
apk)
	[ $# -ge 3 ] || { echo "usage: $0 apk OUT_DIR ABI=APP_A..." >&2; exit 2; }
	out=$(mkdir -p "$2" && cd "$2" && pwd)
	shift 2
	abis=""
	for x in "$@"; do
		abi=${x%%=*} app=$(realpath "${x#*=}")
		link "$abi" "$HERE/lib/$abi/libboink_engine.a" "$HERE/lib/$abi/libboink_jni.a" "$app" "$out/$abi"
		mkdir -p "$out/jniLibs/$abi"
		cp "$out/$abi/stripped/libboink_app.so" "$out/jniLibs/$abi/"
		abis=${abis:+$abis,}$abi
	done
	assemble "$out/jniLibs" "$abis" "$out/build"
	cp "$out/build/outputs/apk/debug/app-debug.apk" "$out/"
	echo "apk.sh: $out/app-debug.apk ($abis)"
	;;
*) echo "usage: $0 link ABI ENGINE_A JNI_A APP_A OUT_DIR | assemble JNI_DIR ABIS BUILD_DIR | apk OUT_DIR ABI=APP_A..." >&2; exit 2 ;;
esac
