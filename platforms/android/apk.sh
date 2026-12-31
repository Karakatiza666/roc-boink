#!/bin/sh
# The final link and the APK of an Android app (experiments/skip-cross-compile PLAN.md A8). In the
# roc-boink-android bundle this file is android/apk.sh, next to lib/<abi>/ (the engine and jni.zig).
#   apk.sh link ABI ENGINE_A JNI_A APP_A OUT_DIR [GPU_A]
#       NDK clang: OUT_DIR/libboink_app.so (debug info kept) and OUT_DIR/stripped/libboink_app.so;
#       an app that uses core GpuDevice also links GPU_A (libboink_gpu.a; see GPU below)
#   apk.sh gpu-lib ABI APP_A JNI_DIR
#       an app that uses core GpuDevice: WGPU_DIR's libwgpu_native.so into JNI_DIR/ABI/ (see GPU below)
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
# GPU (core GpuDevice, GPU14): an app archive with the mark `boink:core.GpuDevice.open!` is linked
# with libboink_gpu.a (the GPU kinds; `apk`, `release`, `bundle`: lib/<abi>/libboink_gpu.a) and gets
# WGPU_DIR/<abi>/libwgpu_native.so (wgpu-native v30.0.0-rb.1, loaded by the engine at the first GPU kind)
# in its APK, and WGPU_DIR/THIRD_PARTY_LICENSES.md as assets/licenses/wgpu-native.md (`apk`,
# `release`, `bundle`; `assemble` takes them from JNI_DIR and the wgpu-native.md next to it). Default WGPU_DIR: wgpu/ next to this file.
# An app without the mark gets neither.
#
# Media (core Asset, Audio, Saves and TextRaster): an app archive with a mark of `media_marks` is linked with
# libboink_media.a, the file beside ENGINE_A (or MEDIA_A). An app without a mark does not get it. The mark of Asset adds
# libboink_packs.a (or PACKS_A), and `gpu-lib` puts its licenses beside JNI_DIR for assets/licenses/boink-packs.md. The mark
# of Audio adds libboink_audio.a (or AUDIO_A) with boink-audio.md in the same way, and an Opus sound in the ASSETS of such
# an app adds libboink_opus.a (or OPUS_A).
#
# WebSocket (`pf.WebSocket`): `release` and `bundle` compile host/sockets/on when a library in JNI_DIR has the mark of
# `opens_socket`, and host/sockets/off when not. A debug APK always has it. `link` keeps the connections of the engine
# (boink_engine_sockets) only in such a library.
#
#   ASSETS            the folder of the files of core Asset, which go to assets/app/ (after `boink build` of an
#                     app with plugins it is .boink/NAME/assets for the app file NAME.roc)
#   ORIENTATION       landscape, portrait or another value of android:screenOrientation, for `apk`, `release`,
#                     `bundle` and `assemble`      (default unspecified)
#   FRAME_TIMES       1: a report of the times of a frame in the log, for `link`, `apk`, `release` and `bundle`: a line with
#                     the tag BoinkTimes every 2 seconds (hostlib/gpu/times.zig, libboink_times.a beside ENGINE_A or
#                     TIMES_A). Another app has nothing of it
#   FULLSCREEN        1: the app hides the bars of the system, and a gpu-surface goes under the camera
#
# The app's icon and the image of its launch screen (`apk`, `release`, `bundle` and `assemble`), each a PNG file:
#   APP_ICON          a square icon, at least 432 x 432 px; the system cuts its corners    (default the Boink logo)
#   LAUNCH_IMAGE      a square image; keep the art in its middle two thirds (576 x 576 px) (default the Boink logo)
# The app's identity, from the environment (`apk`, `release`, `bundle` and `assemble` with release or
# bundle; a debug `assemble`, the host of `boink dev`, always has dev.boink.host):
#   APP_ID            the application id, as com.example.notes          (default dev.boink.host)
#   APP_NAME          the name under the icon                           (default Boink)
#   VERSION_CODE      a whole number from 1; a store wants it to grow   (default 1)
#   VERSION_NAME      the version that people see                       (default 0.1)
#   KEYSTORE          your key store file; signs the release APK and the AAB
#   KEY_ALIAS, KEYSTORE_PASSWORD, KEY_PASSWORD (default KEYSTORE_PASSWORD): the key in KEYSTORE
# `release` and `bundle` need the first four.
# ABI: arm64-v8a or x86_64. Needs the NDK (ANDROID_NDK_HOME, of Linux, macOS or Windows with a POSIX shell), the SDK (ANDROID_HOME), Java 21, Gradle.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
export ANDROID_HOME=${ANDROID_HOME:-/opt/android-sdk}
NDK=${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/27.2.12479018}
# An NDK has one prebuilt toolchain, the one of the machine it was downloaded for: linux-x86_64,
# darwin-x86_64 (also on Apple silicon) or windows-x86_64.
for BIN in "$NDK"/toolchains/llvm/prebuilt/*/bin; do break; done
GRADLE=${GRADLE:-gradle}
# minSdk of host/app/build.gradle.kts.
API=29

triple() { case $1 in arm64-v8a) echo aarch64-linux-android ;; x86_64) echo x86_64-linux-android ;; *) echo "apk.sh: unknown ABI $1" >&2; exit 2 ;; esac; }

# One-way NEEDED (bionic only), no undefined name (-z defs), no text relocation, 16 KiB pages,
# JNI_OnLoad the only export (engine/libboink_app.map), unreached code dropped (A0-REPORT.md).
# An app that uses core GpuDevice: libboink_gpu.a, pulled in by its table (the engine's reference is weak).
link() { # ABI ENGINE_A JNI_A APP_A OUT_DIR [GPU_A]
	[ -d "$BIN" ] || die "no NDK toolchain in $NDK (set ANDROID_NDK_HOME)"
	mkdir -p "$5/stripped"
	set --  "$@" ""
	gpu=""
	if grep -aq 'boink:core.GpuDevice.open!' "$4"; then
		[ -n "$6" ] && [ -f "$6" ] || die "$4 uses core GpuDevice: give libboink_gpu.a (${6:-none})"
		gpu="-Wl,-u,boink_gpu_api $6"
	fi
	media=""
	if uses_media "$4"; then
		media=${MEDIA_A:-$(dirname "$2")/libboink_media.a}
		[ -f "$media" ] || die "$4 uses files, sounds, saves or texts of core: no $media (set MEDIA_A)"
		media="-Wl,-u,boink_media_api $media"
		# Each library before the one that needs it, which has a weak null with the name of its table.
		if opens_assets "$4"; then
			packs=${PACKS_A:-$(dirname "$2")/libboink_packs.a}
			[ -f "$packs" ] || die "$4 calls Asset.open!: no $packs (set PACKS_A)"
			media="-Wl,-u,boink_packs_api $packs $media"
		fi
		if opens_audio "$4"; then
			audio=${AUDIO_A:-$(dirname "$2")/libboink_audio.a}
			[ -f "$audio" ] || die "$4 calls Audio.open!: no $audio (set AUDIO_A)"
			media="-Wl,-u,boink_audio_api $audio $media"
			if has_opus; then
				opus=${OPUS_A:-$(dirname "$2")/libboink_opus.a}
				[ -f "$opus" ] || die "$ASSETS has Opus sounds: no $opus (set OPUS_A)"
				media="-Wl,-u,boink_opus_api $opus $media"
			fi
		fi
	fi
	times=""
	if [ "${FRAME_TIMES:-0}" = 1 ]; then
		times=${TIMES_A:-$(dirname "$2")/libboink_times.a}
		[ -f "$times" ] || die "FRAME_TIMES=1: no $times (set TIMES_A)"
		times="-Wl,-u,boink_times_api $times"
	fi
	socket=""
	if opens_socket "$4"; then socket=-Wl,--defsym=boink_use_sockets=boink_jni_sockets; fi
	# shellcheck disable=SC2086
	"$BIN/$(triple "$1")$API-clang" -shared -o "$5/libboink_app.so" -Wl,-soname,libboink_app.so \
		-Wl,-z,defs -Wl,-z,text -Wl,-z,max-page-size=16384 -Wl,-z,common-page-size=16384 \
		-Wl,--gc-sections -Wl,--version-script="$HERE/engine/libboink_app.map" -Wl,-u,JNI_OnLoad \
		-Wl,--start-group "$3" "$2" "$4" $gpu $media $times $socket -Wl,--end-group -llog -lm -ldl
	"$BIN/llvm-strip" --strip-all -o "$5/stripped/libboink_app.so" "$5/libboink_app.so"
}

# The texts that core sends with the calls of libboink_media (zig/boink/src/media.zig).
media_marks='boink:core.Asset.open!.media
boink:core.TextRaster.media
boink:core.Audio.open!.media
boink:core.Saves.libmedia'

# The text that `WebSocket.connect!` sends with its question for the network (platforms/android/WebSocket.roc).
opens_socket() { grep -aqrF 'boink:pf.WebSocket.connect!' "$1"; }

uses_media() { grep -aqF "$media_marks" "$1"; }
opens_assets() { grep -aqF 'boink:core.Asset.open!.media' "$1"; }
opens_audio() { grep -aqF 'boink:core.Audio.open!.media' "$1"; }

# ASSETS has an Opus sound: its first bytes (hostlib/opus/slice.zig).
has_opus() {
	[ -n "${ASSETS:-}" ] || return 1
	[ -d "$ASSETS" ] || die "ASSETS=$ASSETS: no such folder"
	[ -n "$(find -L "$ASSETS" -type f -exec env LC_ALL=C grep -laF "$(printf '\216BkOpus\001')" {} +)" ]
}

# The notices every APK carries as assets/licenses/ (boink.md: the code of the platform, bionic crt BSD-2-Clause, Apache-2.0 of AndroidX); repo or bundle layout.
# With a libwgpu_native.so in JNI_DIR, also wgpu-native.md (the file next to JNI_DIR).
notices() { # BUILD_DIR JNI_DIR: prints the asset root
	d=$1/license-assets/licenses
	rm -rf "$1/license-assets"
	mkdir -p "$d"
	for r in "$HERE/../.." "$HERE/.."; do [ -f "$r/licenses/android-ndk/bionic-crt-BSD-2-Clause.txt" ] && break; done || true
	cp "$r/licenses/android-ndk/bionic-crt-BSD-2-Clause.txt" "$d/" || { echo "apk.sh: no licenses/android-ndk/bionic-crt-BSD-2-Clause.txt" >&2; exit 2; }
	for a in "$HERE/LICENSE-APACHE" "$HERE/../LICENSE-APACHE"; do [ -f "$a" ] && break; done || true
	for n in "$HERE/NOTICES.md" "$HERE/../NOTICES.md"; do [ -f "$n" ] && break; done || true
	cp "$n" "$d/boink.md" || { echo "apk.sh: no NOTICES.md of the platform" >&2; exit 2; }
	cp "$a" "$d/apache-2.0-androidx.txt" || { echo "apk.sh: no LICENSE-APACHE" >&2; exit 2; }
	if ls "$2"/*/libwgpu_native.so > /dev/null 2>&1; then
		cp "$2/../wgpu-native.md" "$d/wgpu-native.md" || { echo "apk.sh: libwgpu_native.so in $2 and no wgpu-native.md next to it" >&2; exit 2; }
	fi
	for part in packs audio opus; do
		if [ -f "$2/../boink-$part.md" ]; then cp "$2/../boink-$part.md" "$d/"; fi
	done
	if has_opus; then
		for so in "$2"/*/libboink_app.so; do
			opens_audio "$so" || continue
			LC_ALL=C grep -aqF 'boink:libboink_opus' "$so" || { echo "apk.sh: $ASSETS has Opus sounds, but $so was linked without their decoder: set ASSETS for \`link\` too" >&2; exit 2; }
		done
	fi
	if [ -n "${ASSETS:-}" ]; then
		[ -d "$ASSETS" ] || { echo "apk.sh: ASSETS=$ASSETS: no such folder" >&2; exit 2; }
		cp -RL "$ASSETS" "$1/license-assets/app"
	fi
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

png() { # VARIABLE FILE: stops when FILE is no PNG file
	[ -f "$2" ] && [ "$(head -c 4 "$2" | tail -c 3)" = PNG ] || die "$1=$2: not a PNG file"
}

# The resources of APP_ICON and LAUNCH_IMAGE in BUILD_DIR, which replace those of the same name in
# src/main: prints the resource directory.
app_resources() { # BUILD_DIR
	r=$1/app-res
	rm -rf "$r"
	mkdir -p "$r/drawable-nodpi"
	if [ -n "${APP_ICON:-}" ]; then
		png APP_ICON "$APP_ICON"
		cp "$APP_ICON" "$r/drawable-nodpi/app_icon.png"
		mkdir -p "$r/drawable" "$r/mipmap-anydpi"
		# An adaptive icon is 108 dp and shows its middle 72 dp: the inset puts the whole image there.
		cat > "$r/drawable/app_icon_foreground.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<inset xmlns:android="http://schemas.android.com/apk/res/android" android:drawable="@drawable/app_icon" android:inset="16.7%" />
XML
		cat > "$r/mipmap-anydpi/ic_launcher.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@color/ic_launcher_background" />
  <foreground android:drawable="@drawable/app_icon_foreground" />
</adaptive-icon>
XML
	fi
	if [ -n "${LAUNCH_IMAGE:-}" ]; then
		png LAUNCH_IMAGE "$LAUNCH_IMAGE"
		cp "$LAUNCH_IMAGE" "$r/drawable-nodpi/splash_icon.png"
	fi
	(cd "$r" && pwd)
}

# The library of an app that uses core GpuDevice into JNI_DIR, and the notices of it and of the libraries of hostlib/media and hostlib/opus beside JNI_DIR.
gpu_lib() { # ABI APP_A JNI_DIR
	rm -f "$3/../boink-packs.md" "$3/../boink-audio.md" "$3/../boink-opus.md"
	if opens_assets "$2"; then
		for m in "$HERE/media/PACKS-LICENSES.md" "$HERE/../../hostlib/media/PACKS-LICENSES.md"; do [ -f "$m" ] && break; done || true
		cp "$m" "$3/../boink-packs.md" || die "$2 calls Asset.open!: no licenses of libboink_packs"
		# `boink dev` sends the files to the device itself.
		[ -n "${ASSETS:-}" ] || [ -n "${BOINK_DEV:-}" ] || echo "apk.sh: note: $2 opens files of assets/, and the APK has none: set ASSETS (after boink build of an app with plugins it is .boink/NAME/assets)" >&2
	fi
	if opens_audio "$2"; then
		for m in "$HERE/media/AUDIO-LICENSES.md" "$HERE/../../hostlib/media/AUDIO-LICENSES.md"; do [ -f "$m" ] && break; done || true
		cp "$m" "$3/../boink-audio.md" || die "$2 calls Audio.open!: no licenses of libboink_audio"
		if has_opus; then
			for m in "$HERE/media/OPUS-LICENSE.md" "$HERE/../../hostlib/opus/LICENSE.md"; do [ -f "$m" ] && break; done || true
			cp "$m" "$3/../boink-opus.md" || die "$ASSETS has Opus sounds: no license of libboink_opus"
		fi
	fi
	# An app with no mark: none, also not one of an earlier build into the same JNI_DIR.
	grep -aq 'boink:core.GpuDevice.open!' "$2" || { rm -f "$3/$1/libwgpu_native.so"; return 0; }
	w=${WGPU_DIR:-$HERE/wgpu}
	[ -f "$w/$1/libwgpu_native.so" ] || die "$2 uses core GpuDevice: no $w/$1/libwgpu_native.so (set WGPU_DIR)"
	[ -f "$w/THIRD_PARTY_LICENSES.md" ] || die "$2 uses core GpuDevice: no $w/THIRD_PARTY_LICENSES.md (set WGPU_DIR)"
	cp "$w/$1/libwgpu_native.so" "$3/$1/"
	cp "$w/THIRD_PARTY_LICENSES.md" "$3/../wgpu-native.md"
}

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
	task=:app:assembleDebug sign="" links="" res="" id=${5:-}
	mkdir -p "$3"
	lic=$(notices "$3" "$1")
	if [ -n "${URL_SCHEME:-}" ]; then
		links=$(link_manifest "$3")
		links=-PlinkManifest=$links
	fi
	if [ -n "${APP_ICON:-}${LAUNCH_IMAGE:-}" ]; then
		res=$(app_resources "$3")
		res=-PappRes=$res
	fi
	case ${4:-} in release) task=:app:assembleRelease id=identity ;; bundle) task=:app:bundleRelease id=identity ;; esac
	if [ -n "${4:-}" ] && [ "${BOINK_RELEASE_DEBUG_SIGN:-0}" = 1 ]; then sign=-PreleaseDebugSign=1; fi
	sockets=""
	# `boink dev` puts later builds of the app into the same host, so a debug host always has it.
	if [ -z "${4:-}" ] || opens_socket "$1"; then sockets=-Psockets=1; fi
	case ${ORIENTATION:-} in *[!A-Za-z]*) die "ORIENTATION=$ORIENTATION: a value of android:screenOrientation" ;; esac
	screen="${ORIENTATION:+-Porientation=$ORIENTATION} ${FULLSCREEN:+-PfullScreen=$FULLSCREEN}"
	if [ -n "$id" ]; then
		identity
		id=-Pidentity=1
	fi
	# shellcheck disable=SC2086
	"$GRADLE" --no-daemon -q -p "$HERE" --project-cache-dir "$3/gradle" \
		-PjniLibs="$1" -PlicenseAssets="$lic" -Pabis="$2" -PbuildDir="$3" -Pkotlin.project.persistent.dir="$3/kotlin" $sign $links $res $screen $sockets $id $task
}

case ${1:-} in
gpu-lib) [ $# = 4 ] || { echo "usage: $0 gpu-lib ABI APP_A JNI_DIR" >&2; exit 2; }; gpu_lib "$2" "$3" "$4" ;;
link) [ $# = 6 ] || [ $# = 7 ] || { echo "usage: $0 link ABI ENGINE_A JNI_A APP_A OUT_DIR [GPU_A]" >&2; exit 2; }; shift; link "$@" ;;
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
		link "$abi" "$HERE/lib/$abi/libboink_engine.a" "$HERE/lib/$abi/libboink_jni.a" "$app" "$out/$abi" "$HERE/lib/$abi/libboink_gpu.a"
		mkdir -p "$out/jniLibs/$abi"
		cp "$out/$abi/stripped/libboink_app.so" "$out/jniLibs/$abi/"
		gpu_lib "$abi" "$app" "$out/jniLibs"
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
