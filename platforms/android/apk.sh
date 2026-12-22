#!/bin/sh
# The final link and the APK of an Android app (experiments/skip-cross-compile PLAN.md A8). In the
# roc-boink-android bundle this file is android/apk.sh, next to lib/<abi>/ (the engine and jni.zig).
#   apk.sh link ABI ENGINE_A JNI_A APP_A OUT_DIR
#       NDK clang: OUT_DIR/libboink_app.so (debug info kept) and OUT_DIR/stripped/libboink_app.so
#   apk.sh assemble JNI_DIR ABIS BUILD_DIR [release|bundle]
#       Gradle assembleDebug of the host (JNI_DIR/<abi>/libboink_app.so, ABIS a comma list):
#       BUILD_DIR/outputs/apk/debug/app-debug.apk. Every APK has assets/licenses/ (bionic notice). With release: assembleRelease (R8, no Probe),
#       BUILD_DIR/outputs/apk/release/app-release.apk signed with the debug key when
#       BOINK_RELEASE_DEBUG_SIGN=1, else app-release-unsigned.apk (sign it with your own key).
#       With URL_SCHEME=NAME (`assemble` and `apk`): the app opens `NAME://...` links (NAME is a
#       lower-case letter, then letters, digits, `+`, `-`, `.`; not http or https).
#       With bundle: bundleRelease, BUILD_DIR/outputs/bundle/release/app-release.aab (signed as the release APK).
#   apk.sh apk|release|bundle OUT_DIR ABI=APP_A...
#       (the bundle) link each app archive (`boink build --target=arm64glibc|x64glibc`) with
#       lib/<abi>/, then assemble: apk OUT_DIR/app-debug.apk; release OUT_DIR/app-release.apk (or
#       app-release-unsigned.apk); bundle OUT_DIR/app-release.aab, the file that Google Play takes.
#
# The app's identity, from the environment (`apk`, `release`, `bundle` and `assemble` with release or
# bundle; a debug `assemble`, the host of `boink dev`, always has dev.boink.host):
#   APP_ID            the application id, as com.example.notes          (default dev.boink.host)
#   APP_NAME          the name under the icon                           (default Boink)
#   VERSION_CODE      a whole number from 1; a store wants it to grow   (default 1)
#   VERSION_NAME      the version that people see                       (default 0.1)
#   KEYSTORE          your key store file; signs the release APK and the AAB
#   KEY_ALIAS, KEYSTORE_PASSWORD, KEY_PASSWORD (default KEYSTORE_PASSWORD): the key in KEYSTORE
# `release` and `bundle` need the first four.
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

die() { echo "apk.sh: $1" >&2; exit 2; }

# Checks the identity variables that are set; KEYSTORE becomes an absolute path (Gradle runs in another directory).
identity() {
	if [ -n "${APP_ID:-}" ]; then
		printf '%s\n' "$APP_ID" | grep -Eqx '[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+' ||
			die "APP_ID=$APP_ID: two or more parts with dots, each a letter, then letters, digits or _ (com.example.notes)"
	fi
	case ${APP_NAME:-} in [@?]*) die "APP_NAME=$APP_NAME: the name cannot start with @ or ?" ;; esac
	if [ -n "${VERSION_CODE:-}" ]; then
		case $VERSION_CODE in 0* | *[!0-9]* | ???????????*) die "VERSION_CODE=$VERSION_CODE: a whole number from 1 to 2100000000" ;; esac
		[ "$VERSION_CODE" -le 2100000000 ] || die "VERSION_CODE=$VERSION_CODE: a whole number from 1 to 2100000000"
	fi
	if [ -n "${KEYSTORE:-}" ]; then
		[ -f "$KEYSTORE" ] || die "KEYSTORE=$KEYSTORE: no such file"
		[ -n "${KEY_ALIAS:-}" ] && [ -n "${KEYSTORE_PASSWORD:-}" ] || die "KEYSTORE needs KEY_ALIAS and KEYSTORE_PASSWORD"
		KEYSTORE=$(realpath "$KEYSTORE")
		export KEYSTORE
	fi
}

assemble() { # JNI_DIR ABIS BUILD_DIR [release|bundle] [identity]
	task=:app:assembleDebug sign="" links="" id=${5:-}
	mkdir -p "$3"
	lic=$(notices "$3")
	if [ -n "${URL_SCHEME:-}" ]; then
		links=$(link_manifest "$3")
		links=-PlinkManifest=$links
	fi
	case ${4:-} in release) task=:app:assembleRelease id=identity ;; bundle) task=:app:bundleRelease id=identity ;; esac
	if [ -n "${4:-}" ] && [ "${BOINK_RELEASE_DEBUG_SIGN:-0}" = 1 ]; then sign=-PreleaseDebugSign=1; fi
	if [ -n "$id" ]; then
		identity
		id=-Pidentity=1
	fi
	# shellcheck disable=SC2086
	"$GRADLE" --no-daemon -q -p "$HERE" --project-cache-dir "$3/gradle" \
		-PjniLibs="$1" -PlicenseAssets="$lic" -Pabis="$2" -PbuildDir="$3" -Pkotlin.project.persistent.dir="$3/kotlin" $sign $links $id $task
}

case ${1:-} in
link) [ $# = 6 ] || { echo "usage: $0 link ABI ENGINE_A JNI_A APP_A OUT_DIR" >&2; exit 2; }; link "$2" "$3" "$4" "$5" "$6" ;;
assemble)
	[ $# = 4 ] || { [ $# = 5 ] && { [ "$5" = release ] || [ "$5" = bundle ]; }; } || { echo "usage: $0 assemble JNI_DIR ABIS BUILD_DIR [release|bundle]" >&2; exit 2; }
	assemble "$2" "$3" "$4" "${5:-}"
	;;
apk | release | bundle)
	cmd=$1
	[ $# -ge 3 ] || { echo "usage: $0 $cmd OUT_DIR ABI=APP_A..." >&2; exit 2; }
	if [ "$cmd" != apk ]; then
		for v in APP_ID APP_NAME VERSION_CODE VERSION_NAME; do
			eval "[ -n \"\${$v:-}\" ]" || die "$cmd: set $v (the app's identity in a store)"
		done
	fi
	# A bad value fails before the link.
	identity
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
	case $cmd in
	apk) made=apk/debug/app-debug.apk variant="" ;;
	release)
		made=apk/release/app-release-unsigned.apk variant=release
		if [ -n "${KEYSTORE:-}" ] || [ "${BOINK_RELEASE_DEBUG_SIGN:-0}" = 1 ]; then made=apk/release/app-release.apk; fi
		;;
	bundle) made=bundle/release/app-release.aab variant=bundle ;;
	esac
	assemble "$out/jniLibs" "$abis" "$out/build" "$variant" identity
	cp "$out/build/outputs/$made" "$out/"
	echo "apk.sh: $out/${made##*/} ($abis)"
	if [ "$cmd" != apk ] && [ -z "${KEYSTORE:-}" ]; then echo "apk.sh: no KEYSTORE: sign the file with your own key before a store takes it" >&2; fi
	;;
*) echo "usage: $0 link ABI ENGINE_A JNI_A APP_A OUT_DIR | assemble JNI_DIR ABIS BUILD_DIR [release|bundle] | apk|release|bundle OUT_DIR ABI=APP_A..." >&2; exit 2 ;;
esac
