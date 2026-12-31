#!/usr/bin/env bash
# The iOS apps on macOS with Xcode, with no Xcode project (docs/MOBILE_ANIMATION_DESIGN.md 9, 10.1; docs/MOBILE_DEV_DESIGN.md 3.2).
# The sources: platforms/ios/host/{Core,Render} are shared; Replay/ is the replay app, Live/ the host of a Roc app.
#   scripts/ios.sh lib                    zig-out/anim/<slice>/libboink_anim.a, the shared parser (zig build anim-test)
#   scripts/ios.sh app [SOURCES [APP]]    swiftc builds the replay app APP (default .tmp/ios/BoinkReplay.app) from SOURCES (default platforms/ios/host)
#   scripts/ios.sh test oldest|newest OUT boots an iPhone on that runtime, plays every case, checks them with tests/ios/check.py
#   scripts/ios.sh mutants OUT            on the booted simulator: each mutant of tests/ios/app_mutants.py must fail
#   scripts/ios.sh live-host sim|device   swiftc builds Core, Render and Live into .tmp/ios/live/<slice>/libboink_host.a
#   scripts/ios.sh link sim|device APP_A OUT.app [--bundle-id ID] [--name NAME] [--version V] [--build N] [--sign IDENTITY] [--scheme SCHEME] [--icon PNG] [--launch-image PNG] [--assets DIR] [--orientation landscape|portrait|all] [--fullscreen]
#                                         marks the app archive APP_A for iOS (boink ios-retag, on a copy), links it with the host, the
#                                         engine (zig build ios-engine) and the parser into OUT.app; sim: signed ad hoc; device: signed
#                                         with IDENTITY, else unsigned (a device needs a provisioning profile of the developer);
#                                         SCHEME: the app opens `SCHEME://...` links (CFBundleURLTypes; a-z, then a-z 0-9 + - .);
#                                         --name: the name under the icon and of the executable (default: OUT without .app); --version: the version that
#                                         people see (default 1.0); --build: the build number, which a store wants to grow (default 1);
#                                         --icon: the app icon, a 1024 x 1024 PNG with no transparency; --launch-image: the image of the
#                                         launch screen, a square PNG whose pixel size is 3 times its size in points (both default to the Boink logo);
#                                         --assets: the folder of the files of core Asset (after `boink build` of an app with plugins it is
#                                         .boink/NAME/assets for the app file NAME.roc); --orientation: the sides that may be up (default all,
#                                         but not upside down); --fullscreen: no status bar and no home indicator, as for a game
# An app archive with a mark of core Asset, Audio, Saves or TextRaster is linked with libboink_media.a, and one with the mark of core GpuDevice
# with libboink_gpu.a and libwgpu_native.a (zig build -Dgpu ios-wgpu), all beside the engine. The bundle then has their licenses in
# licenses/. An app without a mark gets neither.
# Paths are from the repository root. Build files: .tmp/ios. Environment: IOS_MIN (default 17.0), DEVELOPER_DIR, BOINK (default zig-out/bin/boink), IOS_HOST_LIB, IOS_ENGINE_LIB,
# IOS_ANIM_LIB, IOS_MEDIA_LIB, IOS_AUDIO_LIB, IOS_OPUS_LIB, IOS_GPU_LIB, IOS_WGPU_LIB (the libraries of link; defaults: the outputs of live-host, zig build ios-engine and zig build anim-test).
#
# The copy in a release bundle (ios/ios.sh of roc-boink-ios, scripts/release-ios.sh) has only `link`: the libraries are beside it in
# lib/<slice>/ (but libwgpu_native.a, which `link` downloads for the first app that uses the GPU) and the Info.plist and the assets in app/, paths are from the caller's directory, nothing is written beside the script,
# BOINK is `boink` on PATH, and Xcode needs the Swift of swift-version or newer.
set -euo pipefail
SELF=$(cd "$(dirname "$0")" && pwd)
KIT=""
if [ -f "$SELF/app/Info.plist" ]; then
	KIT=$SELF
	[ "${1:-}" = link ] || { echo "ios: usage: sh ios.sh link sim|device APP_A OUT.app [--bundle-id ID] [--name NAME] [--version V] [--build N] [--sign IDENTITY] [--scheme SCHEME] [--icon PNG] [--launch-image PNG] [--assets DIR] [--orientation landscape|portrait|all] [--fullscreen]" >&2; exit 2; }
	WORK=$(mktemp -d "${TMPDIR:-/tmp}/boink-ios.XXXXXX")
	trap 'rm -rf "$WORK"' EXIT
	BOINK=${BOINK:-boink}
	PLIST=$KIT/app/Info.plist
	ASSETS=$KIT/app/Assets.xcassets
	LIBRARIES_C=$KIT/app/Libraries.c AUDIO_SESSION_M=$KIT/app/AudioSession.m WEB_SOCKETS_M=$KIT/app/WebSockets.m HEADERS=$KIT/include
	NOTICES=$KIT/app/licenses
else
	cd "$SELF/.."
	WORK=.tmp/ios
	BOINK=${BOINK:-zig-out/bin/boink}
	PLIST=platforms/ios/host/Live/Info.plist
	ASSETS=platforms/ios/host/Assets.xcassets
	LIBRARIES_C=platforms/ios/host/Live/Libraries.c AUDIO_SESSION_M=platforms/ios/host/Live/AudioSession.m WEB_SOCKETS_M=platforms/ios/host/Live/WebSockets.m HEADERS=platforms/macos/engine
	NOTICES=""
	mkdir -p "$WORK"
fi
BUNDLE=boink.ios.replay
LIB=zig-out/anim/ios-simulator-arm64/libboink_anim.a

# macOS has no `timeout`.
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }

lib() { tools/zig/zig build anim-test --summary all; }

app() {
	local src=${1:-platforms/ios/host} app=${2:-$WORK/BoinkReplay.app} n
	rm -rf "$app"
	mkdir -p "$app/cases"
	xcrun --sdk iphonesimulator swiftc -target "arm64-apple-ios${IOS_MIN:-17.0}-simulator" -swift-version 5 -O -parse-as-library -module-name BoinkReplay \
		-module-cache-path "$WORK/modules" -import-objc-header hostlib/anim/boink_anim.h "$src"/Core/*.swift "$src"/Render/*.swift "$src"/Replay/*.swift "$LIB" -o "$app/BoinkReplay"
	# The launch screen and the icon: Assets.xcassets compiled to Assets.car (and the icon files); actool writes the CFBundleIcons keys to a partial plist.
	xcrun actool "$src/Assets.xcassets" --compile "$app" --platform iphonesimulator --minimum-deployment-target "${IOS_MIN:-17.0}" \
		--app-icon AppIcon --target-device iphone --output-partial-info-plist "$WORK/assets-partial.plist" >/dev/null
	cp "$src/Replay/Info.plist" "$app/Info.plist"
	/usr/libexec/PlistBuddy -c "Merge $WORK/assets-partial.plist" "$app/Info.plist"
	python3 -I tests/ios/cases.py "$app/cases"
	# The recordings of real apps. `motion` is played when it is there. routes, sheets and tabs: the native stack (NV12), with no engine.
	for n in fade motion routes sheets tabs; do
		[ -d "tests/mobile/parity/$n" ] || continue
		mkdir "$app/cases/$n"
		cp "tests/mobile/parity/$n/"{turns.bin,intents.txt,state.jsonl} "$app/cases/$n/"
		if [ -f "tests/ios/$n.gaps" ]; then cp "tests/ios/$n.gaps" "$app/cases/$n/gaps"; fi
	done
	codesign --force --sign - "$app"
}

# play OUT MODE CASES ARGS...: one launch of the app; its traces go to OUT/MODE.
play() {
	local out=$1 mode=$2 cases=$3 data
	shift 3
	limit 240 xcrun simctl launch --console-pty --terminate-running-process booted "$BUNDLE" --cases "$cases" "$@" >"$out/$mode.console" 2>&1 || true
	grep -q '^DONE' "$out/$mode.console" || { echo "ios: $mode did not end"; tail -20 "$out/$mode.console"; }
	mkdir -p "$out/traces/$mode"
	data=$(xcrun simctl get_app_container booted "$BUNDLE" data)
	cp "$data/Documents/trace/"* "$out/traces/$mode/"
	rm -rf "$data/Documents/trace"
}

# The cases that check.py measures: not slow (the screenshots) and not the stack recordings (NAV, played on their own).
NAV=routes,sheets,tabs
names() { (cd "$WORK/BoinkReplay.app/cases" && ls | grep -v -x -e slow -e routes -e sheets -e tabs | paste -sd, -); }

boot() {
	local udid
	udid=$(xcrun simctl list -j devices available | python3 -I tests/ios/device.py "$1")
	xcrun simctl shutdown all
	xcrun simctl boot "$udid"
	limit 600 xcrun simctl bootstatus "$udid" -b | tail -1
}

system_motion() {
	xcrun simctl spawn booted defaults write com.apple.Accessibility ReduceMotionEnabled -bool "$1"
	xcrun simctl spawn booted notifyutil -p com.apple.accessibility.reduce.motion.status
}

# shot OUT: the case `slow`, with screenshots of the simulator while it plays.
shot() {
	local out=$1 pid i=0
	rm -f "$out/shot.console" "$out"/shots/*.bmp
	play "$out" shot slow --motion full &
	pid=$!
	while kill -0 $pid 2>/dev/null && [ $i -lt 40 ]; do
		if grep -q 'CASE slow' "$out/shot.console" 2>/dev/null && ! grep -q 'CASE slow played' "$out/shot.console"; then
			i=$((i + 1))
			xcrun simctl io booted screenshot --type=bmp "$out/shots/$(printf %02d $i).bmp" >/dev/null 2>&1 || true
		else
			sleep 0.1
		fi
	done
	wait $pid || true
	python3 -I tests/ios/shot.py "$out"/shots/*.bmp | tee "$out/shot.txt"
}

run() {
	local out=$2 fail=0 i
	mkdir -p "$out/shots"
	echo "== $1, $SECONDS s"
	boot "$1"
	echo "== booted, $SECONDS s"
	xcrun simctl install booted "$WORK/BoinkReplay.app"
	# The first launch on a new simulator is slow and can hang: it is not measured, and it may fail.
	play "$out" warm enter --motion full || true
	rm -rf "$out/traces/warm"
	play "$out" full "$(names)" --motion full
	# Three plays of one batch, in new processes: an order that changes from run to run must not matter.
	for i in 1 2 3 4; do play "$out" "again$i" one_turn --motion full; done
	i=0
	play "$out" reduced enter,reduced,stagger --motion reduced
	system_motion true
	play "$out" system enter,reduced
	system_motion false
	# The stack recordings in UIKit's containers: each plays to its end (the mirror is state.jsonl at each turn, each `left` comes).
	# Their traces have no plays to measure, so they are not in the folder of check.py. One screenshot while they play.
	play "$out" nav "$NAV" --motion full &
	pid=$!
	sleep 12
	xcrun simctl io booted screenshot "$out/shots/nav.png" >/dev/null 2>&1 || true
	wait $pid || true
	mv "$out/traces/nav" "$out/nav-traces"
	for n in ${NAV//,/ }; do grep -q "^CASE $n played" "$out/nav.console" || { echo "ios: the stack recording $n did not play"; fail=1; }; done
	echo "== played, $SECONDS s"
	# The first screenshot of a simulator takes seconds.
	xcrun simctl io booted screenshot --type=bmp "$WORK/first.bmp" >/dev/null 2>&1 || true
	# On a slow runner a screenshot can take longer than the fades, and none is in the middle of one: then one more try.
	shot "$out" || { echo "ios: the screenshots missed the fade, one more try"; shot "$out" || fail=1; }
	for i in "$out"/shots/*.bmp; do sips -s format png -Z 900 "$i" --out "${i%.bmp}.png" >/dev/null; done
	rm -f "$out"/shots/*.bmp
	python3 -I tests/ios/check.py "$out/traces" --md "$out/result.md" || fail=1
	echo "== checked, $SECONDS s"
	return $fail
}

# slice sim|device: SDK, TARGET, DIR (the name of the engine's and the parser's slice) and PLATFORM of Info.plist.
slice() {
	case $1 in
	sim) SDK=iphonesimulator TARGET=arm64-apple-ios${IOS_MIN:-17.0}-simulator DIR=ios-arm64-simulator ANIM=ios-simulator-arm64 PLATFORM=iPhoneSimulator ;;
	device) SDK=iphoneos TARGET=arm64-apple-ios${IOS_MIN:-17.0} DIR=ios-arm64 ANIM=ios-arm64 PLATFORM=iPhoneOS ;;
	*) echo "ios: the slice is sim or device, not '$1'" >&2; exit 2 ;;
	esac
}

# live-host SLICE: the Swift host of a Roc app (Core, Render, Live, and the files that the macOS host has too) as one static library. The engine
# and the parser come at the link.
live_host() {
	local src=platforms/ios/host mac=platforms/macos/host out
	slice "${1:-}"
	out=$WORK/live/$1
	mkdir -p "$out"
	rm -f "$out/libboink_host.a"
	xcrun --sdk "$SDK" swiftc -target "$TARGET" -swift-version 5 -O -wmo -parse-as-library -module-name BoinkLive -emit-library -static \
		-module-cache-path "$WORK/modules" -import-objc-header "$src/Live/Bridge.h" -Xcc -Iplatforms/macos/engine -Xcc -Ihostlib/anim \
		"$src"/Core/*.swift "$src"/Render/*.swift "$src"/Live/*.swift "$mac"/{Pads,Shared,TextEngine}.swift -o "$out/libboink_host.a"
	echo "ios: $out/libboink_host.a ($(wc -c <"$out/libboink_host.a" | tr -d ' ') bytes)"
}

# swift_check: the prebuilt host of a bundle needs the Swift that built it, or a newer one.
swift_check() {
	local need have
	need=$(cat "$KIT/swift-version")
	have=$(xcrun --sdk "$SDK" swiftc --version 2>&1) || { echo "ios link: cannot run swiftc (xcrun): install Xcode" >&2; exit 1; }
	[[ $have =~ Swift\ version\ ([0-9]+)\.([0-9]+) ]] || { echo "ios link: cannot read the Swift version of: $have" >&2; exit 1; }
	if [ "${BASH_REMATCH[1]}" -lt "${need%.*}" ] || { [ "${BASH_REMATCH[1]}" -eq "${need%.*}" ] && [ "${BASH_REMATCH[2]}" -lt "${need#*.}" ]; }; then
		echo "ios link: the host of this release needs Swift $need or newer; xcrun swiftc is ${BASH_REMATCH[1]}.${BASH_REMATCH[2]} (install a newer Xcode, or set DEVELOPER_DIR)" >&2
		exit 1
	fi
}

# The catalog $ASSETS in DIR, with the app's icon and launch image in place of the Boink logo ("" keeps the logo).
app_assets() { # DIR ICON LAUNCH_IMAGE
	cp -R "$ASSETS" "$1"
	if [ -n "$2" ]; then cp "$2" "$1/AppIcon.appiconset/AppIcon-1024.png"; fi
	if [ -n "$3" ]; then
		rm "$1/LaunchLogo.imageset/"*.png
		cp "$3" "$1/LaunchLogo.imageset/LaunchLogo.png"
		cat >"$1/LaunchLogo.imageset/Contents.json" <<'JSON'
{ "images" : [ { "filename" : "LaunchLogo.png", "idiom" : "universal", "scale" : "3x" } ], "info" : { "author" : "xcode", "version" : 1 } }
JSON
	fi
}

# The texts that core sends with the calls of libboink_media (zig/boink/src/media.zig) and at the start of the GPU.
MEDIA_MARKS='boink:core.Asset.open!.media
boink:core.TextRaster.media
boink:core.Audio.open!.media
boink:core.Saves.libmedia'
PACKS_MARK='boink:core.Asset.open!.media'
AUDIO_MARK='boink:core.Audio.open!.media'
GPU_MARK='boink:core.GpuDevice.open!'
# platforms/ios/WebSocket.roc
SOCKET_MARK='boink:pf.WebSocket.connect!'

# has_opus DIR: a file of DIR has an Opus sound: its first bytes (hostlib/opus/slice.zig).
has_opus() { [ -n "$(find -L "$1" -type f -exec env LC_ALL=C grep -laF "$(printf '\216BkOpus\001')" {} +)" ]; }

# library VARIABLE DEFAULT HOW: the path of a library of link in LIBRARY.
library() {
	LIBRARY=${!1:-$2}
	[ -f "$LIBRARY" ] || { echo "ios link: $LIBRARY is missing (in a checkout: $3)" >&2; exit 1; }
}

# The iOS zips of wgpu-native that build.zig.zon pins too, and their SHA-256 (tests/ios/link_check.sh compares the addresses).
WGPU_ZIPS=https://github.com/Karakatiza666/wgpu-native/releases/download/v30.0.0-rb.1

# fetch_wgpu SLICE: LIBRARY is libwgpu_native.a of the slice. The first app that uses the GPU downloads it (22 MB) into the user's cache.
fetch_wgpu() {
	local zip sum dir tmp got
	case $1 in
	sim) zip=wgpu-ios-aarch64-simulator-release.zip sum=fd3c607168571dd059b56b9c644f9746a75d975701babfcb746f28546a74ca2f ;;
	device) zip=wgpu-ios-aarch64-release.zip sum=41fe9b8a375252e26427d98512499e28e9da8f163d45f28d359c19864a71ce74 ;;
	esac
	dir=${XDG_CACHE_HOME:-$HOME/.cache}/boink/wgpu-native
	LIBRARY=$dir/$sum/libwgpu_native.a
	[ ! -f "$LIBRARY" ] || return 0
	mkdir -p "$dir"
	tmp=$(mktemp -d "$dir/.new.XXXXXX")
	echo "ios link: this app uses the GPU: downloading $WGPU_ZIPS/$zip" >&2
	if ! curl -fsSL --retry 3 -o "$tmp/zip" "$WGPU_ZIPS/$zip"; then
		rm -rf "$tmp"
		echo "ios link: the download failed. Without a network, set IOS_WGPU_LIB to lib/libwgpu_native.a of that zip" >&2
		exit 1
	fi
	got=$(shasum -a 256 "$tmp/zip" | cut -d ' ' -f 1)
	if [ "$got" != "$sum" ]; then
		rm -rf "$tmp"
		echo "ios link: $zip has the SHA-256 $got, not $sum: it is not used" >&2
		exit 1
	fi
	mkdir "$tmp/$sum"
	unzip -p "$tmp/zip" lib/libwgpu_native.a > "$tmp/$sum/libwgpu_native.a"
	# Another link can have been faster.
	mv "$tmp/$sum" "$dir/" 2> /dev/null || [ -f "$LIBRARY" ]
	rm -rf "$tmp"
}

# notice OUT NAME SOURCE: the licenses of a library that is in the app.
notice() {
	mkdir -p "$1/licenses"
	if [ -n "$NOTICES" ]; then cp "$NOTICES/$2" "$1/licenses/"; else cp "$3" "$1/licenses/$2"; fi
}

# link SLICE APP_A OUT.app [options]: the app bundle of a Roc app.
link() {
	local which=${1:-} app_a=${2:-} out=${3:-} id=dev.boink.app name="" sign="" version=1.0 build=1 scheme="" icon="" launch_image="" files="" orientation=all fullscreen="" packs="" audio="" opus="" sockets="" png assets host engine anim tmp libs
	local defines=() extra=()
	[ -n "$which" ] && [ -f "$app_a" ] && [ -n "$out" ] || { echo "ios link: usage: link sim|device APP_A OUT.app [--bundle-id ID] [--name NAME] [--version V] [--build N] [--sign IDENTITY] [--scheme SCHEME] [--icon PNG] [--launch-image PNG] [--assets DIR] [--orientation landscape|portrait|all] [--fullscreen] (APP_A: boink build --target=arm64mac)" >&2; exit 2; }
	shift 3
	while [ $# -gt 0 ]; do
		case $1 in
		--bundle-id) id=$2; shift 2 ;;
		--name) name=$2; shift 2 ;;
		--version) version=$2; shift 2 ;;
		--build) build=$2; shift 2 ;;
		--sign) sign=$2; shift 2 ;;
		--scheme) scheme=$2; shift 2 ;;
		--icon) icon=$2; shift 2 ;;
		--launch-image) launch_image=$2; shift 2 ;;
		--assets) files=$2; shift 2 ;;
		--orientation) orientation=$2; shift 2 ;;
		--fullscreen) fullscreen=1; shift ;;
		*) echo "ios link: unknown option $1" >&2; exit 2 ;;
		esac
	done
	case $scheme in
	"") ;;
	http | https | [!a-z]* | *[!a-z0-9+.-]*) echo "ios link: --scheme $scheme: a lower-case letter, then a-z, 0-9, + - . (not http or https)" >&2; exit 2 ;;
	esac
	for png in "$icon" "$launch_image"; do
		[ -z "$png" ] || { [ -f "$png" ] && [ "$(head -c 4 "$png" | tail -c 3)" = PNG ]; } || { echo "ios link: $png: not a PNG file" >&2; exit 2; }
	done
	[ -z "$files" ] || [ -d "$files" ] || { echo "ios link: --assets $files: no such folder" >&2; exit 2; }
	# `boink dev` sends the files to the simulator itself, from this folder.
	local sounds=${files:-${BOINK_DEV_ASSETS:-}}
	case $orientation in landscape | portrait | all) ;; *) echo "ios link: --orientation $orientation: landscape, portrait or all" >&2; exit 2 ;; esac
	slice "$which"
	name=${name:-$(basename "$out" .app)}
	case $name in */*) echo "ios link: --name $name: the name cannot have a /" >&2; exit 2 ;; esac
	[[ $version =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || { echo "ios link: --version $version: one to three numbers with dots (1.2.3)" >&2; exit 2; }
	[[ $build =~ ^[1-9][0-9]*$ ]] || { echo "ios link: --build $build: a whole number from 1" >&2; exit 2; }
	if [ -n "$KIT" ]; then
		libs=$KIT/lib/$DIR host=$libs/libboink_host.a anim=$libs/libboink_anim.a
		swift_check
	else
		libs=zig-out/ios/lib/$DIR host=$WORK/live/$which/libboink_host.a anim=zig-out/anim/$ANIM/libboink_anim.a
	fi
	library IOS_HOST_LIB "$host" "scripts/ios.sh live-host $which"; host=$LIBRARY
	library IOS_ENGINE_LIB "$libs/libboink_engine.a" "zig build ios-engine"; engine=$LIBRARY
	library IOS_ANIM_LIB "$anim" "zig build anim-test"; anim=$LIBRARY
	if grep -aqF "$MEDIA_MARKS" "$app_a"; then
		# Each library before the one that needs it, which has a weak null with the name of its table.
		if grep -aqF "$AUDIO_MARK" "$app_a"; then
			if [ -n "$sounds" ] && has_opus "$sounds"; then
				library IOS_OPUS_LIB "$libs/libboink_opus.a" "zig build ios-engine"
				opus=1 extra+=(-Xlinker -u -Xlinker _boink_opus_api "$LIBRARY")
			fi
			library IOS_AUDIO_LIB "$libs/libboink_audio.a" "zig build ios-engine"
			defines+=(-DBOINK_AUDIO) extra+=(-Xlinker -u -Xlinker _boink_audio_api "$LIBRARY" -framework AVFAudio) audio=1
		fi
		if grep -aqF "$PACKS_MARK" "$app_a"; then
			[ -n "$sounds" ] || echo "ios link: note: $app_a opens files of assets/, and $out has none: give --assets (after boink build of an app with plugins it is .boink/NAME/assets)" >&2
			library IOS_PACKS_LIB "$libs/libboink_packs.a" "zig build ios-engine"
			packs=1 extra+=(-Xlinker -u -Xlinker _boink_packs_api "$LIBRARY")
		fi
		library IOS_MEDIA_LIB "$libs/libboink_media.a" "zig build ios-engine"
		defines+=(-DBOINK_MEDIA) extra+=("$LIBRARY")
	fi
	if grep -aqF "$SOCKET_MARK" "$app_a"; then defines+=(-DBOINK_SOCKETS) sockets=1; fi
	if grep -aqF "$GPU_MARK" "$app_a"; then
		defines+=(-DBOINK_GPU)
		library IOS_GPU_LIB "$libs/libboink_gpu.a" "zig build -Dgpu ios-wgpu"; extra+=("$LIBRARY")
		if [ -n "$KIT" ] && [ -z "${IOS_WGPU_LIB:-}" ]; then fetch_wgpu "$which"; else library IOS_WGPU_LIB "$libs/libwgpu_native.a" "zig build -Dgpu ios-wgpu"; fi
		extra+=("$LIBRARY" -framework Metal -framework QuartzCore)
	fi
	[ -x "$BOINK" ] || command -v "$BOINK" >/dev/null || { echo "ios link: no boink at $BOINK (set BOINK; in a checkout: zig build boink): it marks the archive for iOS" >&2; exit 1; }
	tmp=$WORK/link/$which
	rm -rf "$tmp" "$out"
	mkdir -p "$tmp" "$out"
	# Roc builds the archive for macOS: its objects get the iOS platform (MI1: ld refuses a macOS object in an iOS link).
	cp "$app_a" "$tmp/app.a"
	"$BOINK" ios-retag "$which" "$tmp/app.a"
	xcrun --sdk "$SDK" clang -target "$TARGET" -Os ${defines[@]+"${defines[@]}"} -c "$LIBRARIES_C" -o "$tmp/libraries.o"
	if [ -n "$audio" ]; then
		xcrun --sdk "$SDK" clang -target "$TARGET" -Os -fobjc-arc -c "$AUDIO_SESSION_M" -o "$tmp/audio_session.o"
		extra+=("$tmp/audio_session.o")
	fi
	if [ -n "$sockets" ]; then
		xcrun --sdk "$SDK" clang -target "$TARGET" -Os -fobjc-arc -I "$HEADERS" -c "$WEB_SOCKETS_M" -o "$tmp/web_sockets.o"
		extra+=("$tmp/web_sockets.o")
	fi
	# The host has `main` (@main): force_load takes all of it; the engine and the parser give what the app and the host use.
	xcrun --sdk "$SDK" swiftc -target "$TARGET" -Xlinker -force_load -Xlinker "$host" "$tmp/libraries.o" "$tmp/app.a" "$engine" "$anim" \
		${extra[@]+"${extra[@]}"} -Xlinker -dead_strip -o "$out/$name"
	notice "$out" boink.md platforms/ios/NOTICES.md
	[ -z "$packs" ] || notice "$out" boink-packs.md hostlib/media/PACKS-LICENSES.md
	[ -z "$audio" ] || notice "$out" boink-audio.md hostlib/media/AUDIO-LICENSES.md
	[ -z "$opus" ] || notice "$out" boink-opus.md hostlib/opus/LICENSE.md
	case " ${defines[*]-} " in *" -DBOINK_GPU "*) notice "$out" wgpu-native.md zig-out/ios/wgpu-native.md ;; esac
	# With /. a folder that is a link gives its files.
	if [ -n "$files" ]; then mkdir "$out/assets"; cp -R "$files/." "$out/assets/"; fi
	assets=$tmp/Assets.xcassets
	app_assets "$assets" "$icon" "$launch_image"
	xcrun actool "$assets" --compile "$out" --platform "$SDK" --minimum-deployment-target "${IOS_MIN:-17.0}" \
		--app-icon AppIcon --target-device iphone --output-partial-info-plist "$tmp/assets-partial.plist" >/dev/null
	# Info.plist: the template, the icon keys of actool and the app's identity. The URL type of the scheme: onOpenURL of the
	# live app gives its links to the router (boink_engine_nav_link).
	python3 -I - "$PLIST" "$tmp/assets-partial.plist" "$out/Info.plist" "$id" "$name" "$version" "$build" "$scheme" "$PLATFORM" "$orientation" "$fullscreen" "$sockets" <<'PY'
import plistlib, sys
template, assets, out, ident, name, version, build, scheme, platform, orientation, fullscreen, sockets = sys.argv[1:]
with open(template, "rb") as f:
    info = plistlib.load(f)
with open(assets, "rb") as f:
    info.update(plistlib.load(f))
info.update(CFBundleIdentifier=ident, CFBundleName=name, CFBundleDisplayName=name, CFBundleExecutable=name,
            CFBundleShortVersionString=version, CFBundleVersion=build, CFBundleSupportedPlatforms=[platform])
sides = {"landscape": ["LandscapeLeft", "LandscapeRight"], "portrait": ["Portrait"], "all": ["Portrait", "LandscapeLeft", "LandscapeRight"]}
info["UISupportedInterfaceOrientations"] = ["UIInterfaceOrientation" + s for s in sides[orientation]]
if fullscreen:
    info["BoinkFullscreen"] = True
if sockets:
    # `ws:` in the local network, where no server has a certificate that a phone trusts. The system asks the player with the text.
    info["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
    info["NSLocalNetworkUsageDescription"] = "To connect to a server in your own network."
if scheme:
    info["CFBundleURLTypes"] = [{"CFBundleURLName": ident, "CFBundleURLSchemes": [scheme]}]
with open(out, "wb") as f:
    plistlib.dump(info, f)
PY
	plutil -lint "$out/Info.plist" >/dev/null
	if [ "$which" = sim ]; then
		codesign --force --sign - "$out"
	elif [ -n "$sign" ]; then
		codesign --force --sign "$sign" "$out"
	else
		echo "ios link: $out is not signed: a device needs --sign IDENTITY and a provisioning profile (embedded.mobileprovision) of the developer"
	fi
	echo "ios: $out ($id)"
}

case "${1:-}" in
lib) lib ;;
live-host) live_host "${2:-}" ;;
link) shift; link "$@" ;;
app) shift; app "$@" ;;
test) run "$2" "$3" ;;
mutants) python3 -I tests/ios/app_mutants.py "$2" ;;
play) shift; play "$@" ;;
*) sed -n '2,24p' "$0" >&2; exit 2 ;;
esac
