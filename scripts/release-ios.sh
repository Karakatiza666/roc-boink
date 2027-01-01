#!/usr/bin/env bash
# The iOS half of a release: the platform `roc-boink-ios` as one Roc URL bundle, made on the Mac (the section
# `release-bundle` of the Mac job), with the two package bundles it names. Nothing is signed: no Apple account.
#
#   scripts/release-ios.sh build
#       (Mac) the libraries of the bundle: `zig build -Dgpu ios-engine ios-wgpu anim-test boink` (the GPU downloads wgpu-native, and its
#       license list needs cargo), then `scripts/ios.sh live-host` for the
#       simulator and for devices (arm64 only).
#   scripts/release-ios.sh bundle VERSION [OUT_DIR]
#       (after `build`) OUT_DIR (default dist/ios-VERSION; it must be empty or missing) gets:
#         roc-boink-core-HASH.tar.zst, roc-boink-mobile-HASH.tar.zst   made as scripts/release.sh and release-android.sh make them
#         roc-boink-ios-HASH.tar.zst   the platform:
#           main.roc            core named by its release URL; only the target arm64mac (the Linux test target removed)
#           Host.roc, WebSocket.roc, Worker.roc, LICENSE-UPL (Live/Http.swift), THIRD_PARTY_LICENSES.md, UPSTREAM.md
#           ios/ios.sh          scripts/ios.sh, which in a bundle has only `link` (it needs Xcode and boink)
#           ios/lib/ios-arm64-simulator/, ios/lib/ios-arm64/   libboink_host.a (the prebuilt Swift host), libboink_engine.a,
#                               libboink_anim.a, and for the apps that use them libboink_media.a, libboink_packs.a, libboink_audio.a, libboink_opus.a and libboink_gpu.a (ios.sh downloads libwgpu_native.a);
#                               no debug info
#           ios/include/        boink_engine.h, boink_mobile.h, module.modulemap
#           ios/app/            Info.plist, Assets.xcassets, Libraries.c, AudioSession.{h,m} and WebSockets.{h,m} of the app, licenses/ of the libraries that only some apps have
#           ios/swift-version   MAJOR.MINOR of the swiftc that built the host
#           template/           templates/new/ios (boink new --platform=ios)
#           LICENSE, THIRD_PARTY_NOTICES.md, licenses/ (licenses/boink/: the texts for the Zig code in the libraries)
#         manifest-ios.json     version, commit, run, roc, base_url and one row a bundle; scripts/release-check-macos.sh compares it
#                               with release.sh's manifest.json
#         header-ios.roc        the header of an iOS app
#   scripts/release-ios.sh check OUT_DIR
#       (Mac, needs a simulator runtime) as a user from an empty Roc cache and a local server of OUT_DIR: `boink new
#       --platform=ios --urls manifest-ios.json`, `boink check`, `boink build`, the bundle's ios/ios.sh link for the simulator and
#       for a device, install and launch in the simulator, the first turn's log line.
#   scripts/release-ios.sh self-test
#       (Linux or Mac, after `zig build ios-engine anim-test boink`) `bundle` with a small fake host library for each slice, then
#       the user's steps of `check` with tests/ios/fake_xcode.py in place of xcrun, codesign and plutil. Mutants of the stage and
#       of the manifest must fail. Nothing is published.
#
# The work directories stay in .tmp/ios-release. Environment: ROC (default tools/roc/roc), BOINK (default zig-out/bin/boink),
# BASE_URL, IOS_HOST_DIR (default .tmp/ios/live), IOS_GPU_DIR (default zig-out/ios),
# IOS_SWIFT_VERSION (default: xcrun swiftc), RELEASE_LLVM_BIN
# (scripts/release-normalize.py). Bash 3.2 is enough.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"
roc=${ROC:-$ROOT/tools/roc/roc}
case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
REL=$ROOT/.tmp/ios-release
BOINK=${BOINK:-$ROOT/zig-out/bin/boink}
case $BOINK in /*) ;; *) BOINK=$ROOT/$BOINK ;; esac
PF=platforms/ios
HOST_SRC=$PF/host
NAME=roc-boink-ios
TAB=$'\t'
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh

die() { echo "release-ios: $*" >&2; exit 1; }
# macOS has no `timeout`.
limit() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }

# slice_dirs SLICE: DIR (the name in the bundle and of the engine) and ANIM (of the parser).
slice_dirs() {
	case $1 in
	sim) DIR=ios-arm64-simulator ANIM=ios-simulator-arm64 ;;
	device) DIR=ios-arm64 ANIM=ios-arm64 ;;
	esac
}

build() {
	tools/zig/zig build -Dgpu ios-engine ios-wgpu anim-test boink --summary all
	scripts/ios.sh live-host sim
	scripts/ios.sh live-host device
}

# boink_texts: the license texts of the Zig code, `SOURCE PATH_IN_BUNDLE` a line.
boink_texts() { sed -n 's/^| `\([^`]*\)` | `\([^`]*\)` |.*/\1 \2/p' zig/boink/licenses/README.md; }

# stage_platform TOP CORE_URL SWIFT_VERSION: the platform bundle's tree in TOP, a new directory.
stage_platform() {
	local top=$1 core_url=$2 swift=$3 s f src dest texts gpu=${IOS_GPU_DIR:-zig-out/ios}
	[ ! -e "$top" ] || die "the stage $top is there already"
	# roc bundle needs targets/ (an Archive target has no input file but the app).
	mkdir -p "$top/targets" "$top/ios/include" "$top/ios/app/licenses"
	cp $PF/main.roc $PF/Host.roc $PF/WebSocket.roc $PF/Worker.roc $PF/LICENSE-UPL $PF/THIRD_PARTY_LICENSES.md $PF/UPSTREAM.md "$top/"
	replace "$top/main.roc" 'core: "../../packages/core/main.roc",' "core: \"$core_url\","
	replace "$top/main.roc" '		# The app alone as an archive. arm64mac is the iOS archive (`boink ios-retag` marks it);
		# x64glibc is the Linux test target (`zig build ios-archive`).
' '		# The app alone as an archive: arm64mac is the iOS archive (`boink ios-retag` marks it).
'
	replace "$top/main.roc" '		x64glibc: {
			inputs: [app],
			output: Archive,
		},
' ''
	cp scripts/ios.sh "$top/ios/"
	cp platforms/macos/engine/boink_engine.h platforms/macos/engine/module.modulemap packages/mobile/boink_mobile.h "$top/ios/include/"
	cp $HOST_SRC/Live/Info.plist $HOST_SRC/Live/Libraries.c $HOST_SRC/Live/AudioSession.h $HOST_SRC/Live/AudioSession.m $HOST_SRC/Live/WebSockets.h $HOST_SRC/Live/WebSockets.m "$top/ios/app/"
	cp platforms/ios/NOTICES.md "$top/ios/app/licenses/boink.md"
	cp hostlib/media/PACKS-LICENSES.md "$top/ios/app/licenses/boink-packs.md"
	cp hostlib/media/AUDIO-LICENSES.md "$top/ios/app/licenses/boink-audio.md"
	cp hostlib/opus/LICENSE.md "$top/ios/app/licenses/boink-opus.md"
	cp "$gpu/wgpu-native.md" "$top/ios/app/licenses/" || die "no $gpu/wgpu-native.md (scripts/release-ios.sh build)"
	cp -R $HOST_SRC/Assets.xcassets "$top/ios/app/"
	for s in sim device; do
		slice_dirs $s
		mkdir -p "$top/ios/lib/$DIR"
		for f in "${IOS_HOST_DIR:-$ROOT/.tmp/ios/live}/$s/libboink_host.a" "zig-out/ios/lib/$DIR/libboink_engine.a" "zig-out/anim/$ANIM/libboink_anim.a" \
			"zig-out/ios/lib/$DIR/libboink_media.a" "zig-out/ios/lib/$DIR/libboink_packs.a" "zig-out/ios/lib/$DIR/libboink_audio.a" "zig-out/ios/lib/$DIR/libboink_opus.a" "$gpu/lib/$DIR/libboink_gpu.a"; do
			[ -f "$f" ] || die "no $f (scripts/release-ios.sh build)"
			cp "$f" "$top/ios/lib/$DIR/"
		done
	done
	printf '%s\n' "$swift" > "$top/ios/swift-version"
	# RB1: deterministic ar headers, no debug info (build paths).
	chmod -R u+w "$top/ios/lib"
	python3 -I scripts/release-normalize.py "$top/ios/lib" || die "the libraries of the stage were not normalized"
	notices "$top"
	texts=$(boink_texts) || die "cannot read zig/boink/licenses/README.md"
	while read -r src dest; do
		[ -s "$src" ] || die "no license text $src (for $dest)"
		mkdir -p "$top/$(dirname "$dest")"
		cp "$src" "$top/$dest"
	done <<< "$texts"
	stage_template ios "$top"
}

# check_stage TOP CORE_URL: what a bundle must hold. Its .roc files are the platform's three (and template/); main.roc names core by
# CORE_URL, no package by a path and only the target arm64mac; the link script, the app files and the licenses are the
# repository's; each library of each slice is arm64 for that slice. Returns 1 with a message a problem.
check_stage() {
	local top=$1 core_url=$2 bad=0 f s want got src dest texts
	no() { echo "release-ios: $*" >&2; bad=1; }
	want=$(printf '%s\n' Host.roc WebSocket.roc Worker.roc main.roc)
	got=$(cd "$top" && find . -name '*.roc' ! -path './template/*' | sed 's#^\./##' | LC_ALL=C sort)
	[ "$got" = "$want" ] || no "the stage has other .roc files than main.roc, Host.roc, WebSocket.roc and Worker.roc: $got"
	grep -qF "core: \"$core_url\"," "$top/main.roc" || no "the stage's main.roc does not name core by $core_url"
	! grep -qE '^[^#]*: "\.{1,2}/' "$top/main.roc" || no "the stage's main.roc names a package by a path (a second core)"
	! grep -qE '^[[:space:]]*(x64glibc|arm64glibc|x64mac|x64mingw|wasm32)[[:space:]]*:' "$top/main.roc" || no "the stage's main.roc keeps a target other than arm64mac"
	grep -qE '^[[:space:]]*arm64mac:' "$top/main.roc" || no "the stage's main.roc has no target arm64mac"
	diff -r templates/new/ios "$top/template" > /dev/null 2>&1 || no "the stage's template/ is not templates/new/ios (boink new)"
	cmp -s scripts/ios.sh "$top/ios/ios.sh" || no "the stage has no ios/ios.sh, or another one"
	cmp -s $HOST_SRC/Live/Info.plist "$top/ios/app/Info.plist" || no "the stage has no ios/app/Info.plist, or another one"
	for f in Libraries.c AudioSession.h AudioSession.m WebSockets.h WebSockets.m; do
		cmp -s $HOST_SRC/Live/$f "$top/ios/app/$f" || no "the stage has no ios/app/$f, or another one"
	done
	cmp -s platforms/ios/NOTICES.md "$top/ios/app/licenses/boink.md" || no "the stage has no ios/app/licenses/boink.md, or another text"
	cmp -s hostlib/media/PACKS-LICENSES.md "$top/ios/app/licenses/boink-packs.md" || no "the stage has no ios/app/licenses/boink-packs.md, or another text"
	cmp -s hostlib/media/AUDIO-LICENSES.md "$top/ios/app/licenses/boink-audio.md" || no "the stage has no ios/app/licenses/boink-audio.md, or another text"
	cmp -s hostlib/opus/LICENSE.md "$top/ios/app/licenses/boink-opus.md" || no "the stage has no ios/app/licenses/boink-opus.md, or another text"
	python3 -I scripts/wgpu_notices.py check "$top/ios/app/licenses/wgpu-native.md" >&2 || no "the stage's list of the licenses of wgpu-native is not whole"
	diff -r $HOST_SRC/Assets.xcassets "$top/ios/app/Assets.xcassets" > /dev/null 2>&1 || no "the stage's ios/app/Assets.xcassets is not the host's"
	for f in LICENSE LICENSE-UPL THIRD_PARTY_NOTICES.md THIRD_PARTY_LICENSES.md UPSTREAM.md ios/include/boink_engine.h ios/include/boink_mobile.h ios/include/module.modulemap; do
		[ -s "$top/$f" ] || no "the stage has no $f"
	done
	texts=$(boink_texts) || texts=""
	[ -n "$texts" ] || no "zig/boink/licenses/README.md lists no file"
	while read -r src dest; do
		cmp -s "$src" "$top/$dest" || no "the stage has no $dest, or another text than $src"
	done <<< "$texts"
	grep -qE '^[0-9]+\.[0-9]+$' "$top/ios/swift-version" 2> /dev/null || no "the stage has no ios/swift-version (MAJOR.MINOR)"
	[ -z "$(find "$top" -name '*wgpu_native*')" ] || no "the stage has wgpu-native, which only an app with the GPU needs (34 MB)"
	for s in sim device; do
		slice_dirs $s
		for f in libboink_host.a libboink_engine.a libboink_anim.a libboink_media.a libboink_packs.a libboink_audio.a libboink_opus.a libboink_gpu.a; do
			f=ios/lib/$DIR/$f
			if [ ! -s "$top/$f" ]; then
				no "the stage has no $f"
			else
				python3 -I tests/ios/slice_check.py $s "$top/$f" || no "$f is not the $s slice"
			fi
		done
	done
	[ $bad -eq 0 ]
}

swift_version() {
	if [ -n "${IOS_SWIFT_VERSION:-}" ]; then
		echo "$IOS_SWIFT_VERSION"
		return
	fi
	local v
	v=$(xcrun --sdk iphoneos swiftc --version 2>&1) || die "cannot run xcrun swiftc"
	[[ $v =~ Swift\ version\ ([0-9]+\.[0-9]+) ]] || die "no Swift version in: $v"
	echo "${BASH_REMATCH[1]}"
}

stop_server() {
	[ -n "${serve_pid:-}" ] || return 0
	kill "$serve_pid" 2> /dev/null || true
	wait "$serve_pid" 2> /dev/null || true
	serve_pid=
}

# ios_release VERSION OUT: see `bundle` above. A function for release-lib.sh's bundle(), which reads stage, new and home.
ios_release() {
	local version=$1 out=$2 base swift commit nightly core_file mobile_file platform_file top
	[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
	base=${BASE_URL:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
	base=${base%/}
	# Early: a dirty tree fails in seconds (checked again before the manifest).
	[ "$(git rev-parse HEAD 2> /dev/null || echo unknown)" = unknown ] || release_guard "$ROOT" > /dev/null || die "the tree is dirty"
	python3 -I scripts/licenses-check.py || die "the license files do not agree with the tree"
	# Without rustup, the NDK's LLVM strips Mach-O too (release-normalize.py).
	if [ -z "${RELEASE_LLVM_BIN:-}" ] && ! command -v rustc > /dev/null; then
		export RELEASE_LLVM_BIN=${ANDROID_NDK_HOME:-${ANDROID_HOME:-/opt/android-sdk}/ndk/27.2.12479018}/toolchains/llvm/prebuilt/linux-x86_64/bin
	fi
	swift=$(swift_version)
	mkdir -p "$out" "$REL"
	out=$(cd "$out" && pwd)
	[ -z "$(ls -A "$out")" ] || die "$out is not empty: name a new directory"
	stage=$(mktemp -d "$REL/work.XXXXXX")
	new=$out
	home=$stage/home
	serve_pid=
	trap stop_server EXIT
	new_home "$home"
	mkdir "$stage/serve"
	serve_dir "$stage/serve" "$stage"

	mkdir "$stage/roc-boink-core"
	cp packages/core/*.roc "$stage/roc-boink-core/"
	notices "$stage/roc-boink-core"
	core_file=$(bundle roc-boink-core)
	cp "$out/$core_file" "$stage/serve/"
	fetch "$home" "$stage" "$core_file" package || die "cannot fetch $core_file"
	mobile_stage "$stage/roc-boink-mobile" "$base/$core_file"
	mobile_file=$(bundle roc-boink-mobile)

	top=$stage/$NAME
	stage_platform "$top" "$base/$core_file" "$swift"
	check_stage "$top" "$base/$core_file" || die "the stage of $NAME"
	platform_file=$(bundle "$NAME")
	# The self-test reads the stage.
	echo "$top" > "$REL/last-stage"

	nightly=$(tr -d ' \n' < .roc-version)
	case $("$roc" version) in *"$nightly"*) ;; *) die ".roc-version is $nightly, but $roc is another nightly: the header pins .roc-version" ;; esac
	commit=$(git rev-parse HEAD 2> /dev/null) || commit=unknown
	[ "$commit" = unknown ] || commit+=$(release_guard "$ROOT") || die "the tree is dirty"
	python3 -I - "$out" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$core_file" "$mobile_file" "$platform_file" << 'PY'
import hashlib, json, os, sys
out, version, commit, run, roc, base, core, mobile, platform = sys.argv[1:]
files = []
for name, kind, file in (("roc-boink-core", "package", core), ("roc-boink-mobile", "package", mobile), ("roc-boink-ios", "platform", platform)):
    data = open(os.path.join(out, file), "rb").read()
    files.append({"name": name, "kind": kind, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file,
                  "url": base + "/" + file, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
with open(os.path.join(out, "manifest-ios.json"), "w") as f:
    json.dump({"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": files}, f, indent=2)
    f.write("\n")
PY
	cat > "$out/header-ios.roc" <<-ROC
		# An app on the iOS platform of Boink $version: \`main = App.{ init!, view, ops }\` (a .boink
		# template). \`boink build --target=arm64mac\` makes the app archive; ios/ios.sh of the platform
		# bundle links it (it needs a Mac with Xcode).
		# msgpack: "$(msgpack_url)"
		app [Model, main] {
		${TAB}pf: platform "$base/$platform_file",
		${TAB}core: "$base/$core_file",
		${TAB}mobile: "$base/$mobile_file",
		${TAB}roc: "$nightly",
		}
	ROC
	header_msgpack "$out/header-ios.roc" || die "release-ios: header-ios.roc"
	echo "release-ios: the platform bundle's files:" >&2
	(cd "$top" && find . -type f | sed 's#^\./##' | LC_ALL=C sort | while IFS= read -r f; do printf '%9s  %s\n' "$(wc -c < "$f" | tr -d ' ')" "$f"; done) >&2
	echo "release-ios: $out: $core_file, $mobile_file, $platform_file ($(wc -c < "$out/$platform_file" | tr -d ' ') B), manifest-ios.json, header-ios.roc" >&2
	stop_server
}

# user_build WORK OUT: the user's steps up to the app archive, from an empty Roc cache and a local server of OUT. WORK is a new
# directory. Sets APP (the app directory, with app.a) and KIT (the platform bundle in the Roc cache).
user_build() {
	local w=$1 out=$2 f url="" h log p
	mkdir -p "$w/bin" "$w/serve" "$w/tmp"
	ln -sf "$roc" "$w/bin/roc"
	serve_pid=
	serve_dir "$out" "$w/serve"
	RELEASE_NO_SEED=1 new_home "$w/home"
	for p in roc-boink-core roc-boink-mobile $NAME; do
		f=$(python3 -I -c 'import json, sys; print(*[(x["file"], x["kind"]) for x in json.load(open(sys.argv[1]))["files"] if x["name"] == sys.argv[2]][0])' "$out/manifest-ios.json" "$p") || die "manifest-ios.json has no $p"
		fetch "$w/home" "$w/serve" "${f% *}" "${f#* }" || die "cannot fetch ${f% *}"
		url=${f% *}
	done
	stop_server
	h=${url##*-}
	KIT=$w/home/.cache/roc/packages/${h%.tar.zst}
	APP=$w/app
	diff -r templates/new/ios "$KIT/template" > /dev/null || die "check: the bundle's template/ is not templates/new/ios"
	log=$("$BOINK" new "$APP" --platform=ios --urls="$out/manifest-ios.json" 2>&1) || die "check: boink new --platform=ios: $log"
	grep -qF "cd $APP && boink dev --host=ios" <<< "$log" || die "check: boink new does not name boink dev --host=ios: $log"
	python3 -I scripts/boink-new-check.py compare templates/new/ios "$APP" "$out/manifest-ios.json" >&2 || die "check: the boink new app is not the template"
	for p in "check" "build --target=arm64mac --output=app.a"; do
		# shellcheck disable=SC2086
		if ! log=$(cd "$APP" && env -i HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" PATH="$w/bin:/usr/bin:/bin" TMPDIR="$w/tmp" \
			perl -e 'alarm 500; exec @ARGV or exit 127' "$BOINK" $p --roc=roc src/app.roc 2>&1); then
			printf '%s\n' "$log" | tail -20 >&2
			die "check: boink $p of the new app on the URLs"
		fi
		echo "release-ios: check: boink $p of the new app on the URLs passed" >&2
	done
}

# check OUT: release step for iOS on the Mac (see the header).
check() {
	[ $# = 1 ] && [ -f "$1/manifest-ios.json" ] || die "usage: scripts/release-ios.sh check OUT_DIR (with manifest-ios.json)"
	local out w s platform pid i console
	out=$(cd "$1" && pwd)
	[ -x "$BOINK" ] || die "no $BOINK (tools/zig/zig build boink)"
	mkdir -p "$REL"
	w=$(mktemp -d "$REL/check.XXXXXX")
	serve_pid=
	booted=
	trap 'stop_server; [ -z "$booted" ] || xcrun simctl shutdown "$booted" > /dev/null 2>&1 || true' EXIT
	user_build "$w" "$out"
	touch "$w/before-link"
	for s in sim device; do
		(cd "$APP" && BOINK="$BOINK" bash "$KIT/ios/ios.sh" link $s app.a $s/Counter.app --bundle-id dev.boink.check) >&2 || die "check: ios.sh link $s of the bundle failed"
		platform=$([ $s = sim ] && echo 7 || echo 2)
		python3 -I tests/ios/slice_check.py $s "$APP/$s/Counter.app/Counter" || die "check: the $s app is not for platform $platform"
		echo "release-ios: check: ios.sh link $s of the bundle passed (platform $platform)" >&2
	done
	codesign --verify "$APP/sim/Counter.app" || die "check: the simulator app is not signed ad hoc"
	[ -z "$(find "$KIT" -newer "$w/before-link" -print | head -3)" ] || die "check: ios.sh wrote into the Roc cache"
	booted=$(xcrun simctl list -j devices available | python3 -I tests/ios/device.py newest) || die "check: no iPhone simulator"
	xcrun simctl boot "$booted"
	limit 600 xcrun simctl bootstatus "$booted" -b | tail -1
	xcrun simctl install "$booted" "$APP/sim/Counter.app"
	console=$w/console.txt
	limit 120 xcrun simctl launch --console-pty --terminate-running-process "$booted" dev.boink.check > "$console" 2>&1 &
	pid=$!
	for i in $(seq 1 100); do
		grep -q 'ios: the first turn' "$console" && break
		sleep 1
	done
	xcrun simctl terminate "$booted" dev.boink.check > /dev/null 2>&1 || true
	wait $pid || true
	tr -d '\r' < "$console" >&2
	grep -q '^\[host\] ios: the first turn' <(tr -d '\r' < "$console") || die "check: no first turn of the app in the simulator"
	! grep -q 'boink-ios:' "$console" || die "check: the app stopped with a boink-ios: message"
	python3 -I scripts/release-path-scan.py "$out" "$ROOT" >&2 || die "check: a build path in the bundles"
	echo "release-ios: check: pass (boink new, check, build, link sim and device, the first turn in the simulator)" >&2
}

self_test() {
	local w rel s t core_url m log out n top rc=0 zig=${ZIG:-$ROOT/tools/zig/zig} scan
	[ -x "$BOINK" ] || die "self-test: no $BOINK (tools/zig/zig build boink)"
	mkdir -p "$REL"
	w=$(mktemp -d "$REL/self-test.XXXXXX")
	mkdir -p "$w/rel" "$w/host/sim" "$w/host/device" "$w/fake" "$w/rust" "$w/path" "$w/user"
	rel=$w/rel
	printf 'export fn boink_fake_host() void {}\n' > "$w/fake/host.zig"
	for s in sim device; do
		t=aarch64-ios.17.0
		[ $s = sim ] && t=$t-simulator
		"$zig" build-lib -target "$t" -O ReleaseSmall -femit-bin="$w/host/$s/libboink_host.a" "$w/fake/host.zig"
		slice_dirs $s
		mkdir -p "$w/gpu/lib/$DIR"
		cp "$w/host/$s/libboink_host.a" "$w/gpu/lib/$DIR/libboink_gpu.a"
	done
	for n in COPYRIGHT-library.html Apache-2.0.txt MIT.txt; do echo "the text of $n" > "$w/rust/$n"; done
	{ echo "# wgpu-native"; echo; python3 -I scripts/wgpu_notices.py section "$w/rust"; } > "$w/gpu/wgpu-native.md"
	export IOS_HOST_DIR=$w/host IOS_GPU_DIR=$w/gpu IOS_SWIFT_VERSION=6.2 BASE_URL=https://example.invalid/9.9.9 RELEASE_ALLOW_DIRTY=1
	# Not under `||`: that would switch set -e off inside.
	(ios_release 9.9.9 "$rel")
	top=$(cat "$REL/last-stage")
	[ -f "$rel/header-ios.roc" ] || die "self-test: no header-ios.roc"
	for n in $(sed -n 's/.*"\(https:[^"]*\)",$/\1/p' "$rel/header-ios.roc"); do
		grep -qF "\"url\": \"$n\"" "$rel/manifest-ios.json" || die "self-test: header-ios.roc names $n, which manifest-ios.json does not"
	done
	grep -qx "${TAB}roc: \"$(tr -d ' \n' < .roc-version)\"," "$rel/header-ios.roc" || die "self-test: header-ios.roc does not end with the roc pin"

	# As a user, from a fresh Roc cache.
	user_build "$w/user" "$rel"
	scan=$rel
	if ! command -v zstd > /dev/null; then
		scan=$w/scan
		mkdir -p "$scan"
		tar -czf "$scan/$NAME.tar.gz" -C "$KIT" .
	fi
	python3 -I scripts/release-path-scan.py "$scan" "$ROOT" >&2 || { echo "[release-ios] FAIL: self-test: a build path in the bundles"; rc=1; }
	for n in xcrun codesign plutil; do ln -s "$ROOT/tests/ios/fake_xcode.py" "$w/fake/$n"; done
	ln -s "$BOINK" "$w/path/boink"
	# The bundle's ios.sh from the app directory, with relative paths and boink from PATH.
	link() { (cd "$APP" && env -u BOINK PATH="$w/fake:$w/path:$PATH" FAKE_LOG="$w/$2.log" FAKE_SWIFT="$1" TMPDIR="$w/user/tmp" bash "$KIT/ios/ios.sh" link "$2" app.a "$3" --bundle-id dev.boink.check --scheme demo); }
	touch "$w/before-link"
	for s in sim device; do
		slice_dirs $s
		if log=$(link 6.2 $s $s/Counter.app 2>&1); then
			python3 -I - "$w/$s.log" "$KIT/ios/lib/$DIR" "$APP/$s/Counter.app" $s <<-'PY' || rc=1
				import json, os, plistlib, sys
				log, lib, app, s = sys.argv[1:]
				calls = [json.loads(l) for l in open(log)]
				links = [c for c in calls if "swiftc" in c and "-o" in c]
				want = [os.path.join(lib, f"libboink_{n}.a") for n in ("host", "engine", "anim")]
				if len(links) != 1 or any(w not in links[0] for w in want):
				    sys.exit(f"[release-ios] FAIL: self-test: the {s} link does not take the libraries of the bundle: {links}")
				if any(n in a for a in links[0] for n in ("media", "audio", "opus", "gpu")):
				    sys.exit(f"[release-ios] FAIL: self-test: the {s} app uses no file, sound or GPU, but it has their libraries: {links}")
				notices = os.path.join(app, "licenses")
				if not os.path.isdir(notices) or os.listdir(notices) != ["boink.md"]:
				    sys.exit(f"[release-ios] FAIL: self-test: licenses/ of the {s} app is not boink.md only")
				info = plistlib.load(open(os.path.join(app, "Info.plist"), "rb"))
				got = (info["CFBundleIdentifier"], info["CFBundleExecutable"], info["CFBundleURLTypes"][0]["CFBundleURLSchemes"], os.path.isfile(os.path.join(app, "Assets.car")))
				if got != ("dev.boink.check", "Counter", ["demo"], True):
				    sys.exit(f"[release-ios] FAIL: self-test: the {s} app is {got}")
				if (s == "sim") != any(c[0] == "codesign" for c in calls):
				    sys.exit(f"[release-ios] FAIL: self-test: the {s} app: codesign calls are wrong")
			PY
			python3 -I tests/ios/slice_check.py $s "$w/$s.log.$([ $s = sim ] && echo iphonesimulator || echo iphoneos).a" || { echo "[release-ios] FAIL: self-test: ios.sh did not mark the archive for $s"; rc=1; }
			echo "[release-ios] self-test: ios.sh link $s of the bundle passed"
		else
			printf '%s\n' "$log" >&2
			echo "[release-ios] FAIL: self-test: ios.sh link $s of the bundle"
			rc=1
		fi
	done
	grep -q 'not signed' <<< "$log" || { echo "[release-ios] FAIL: self-test: the device link does not say that the app is not signed"; rc=1; }
	if log=$(link 6.1 sim old/Counter.app 2>&1); then
		echo "[release-ios] FAIL: self-test: a link with an older Swift passed"
		rc=1
	else
		grep -q 'needs Swift 6.2 or newer' <<< "$log" || { echo "[release-ios] FAIL: self-test: older Swift: $log"; rc=1; }
	fi
	link 7.0 sim newer/Counter.app > /dev/null || { echo "[release-ios] FAIL: self-test: a link with a newer Swift failed"; rc=1; }
	if log=$(bash "$KIT/ios/ios.sh" live-host sim 2>&1); then echo "[release-ios] FAIL: self-test: the bundle's ios.sh ran live-host"; rc=1; fi
	[ -z "$(find "$KIT" -newer "$w/before-link" -print | head -3)" ] || { echo "[release-ios] FAIL: self-test: ios.sh wrote into the Roc cache"; rc=1; }
	[ -z "$(find "$w/user/tmp" -maxdepth 1 -name 'boink-ios.*')" ] || { echo "[release-ios] FAIL: self-test: ios.sh left its work directory"; rc=1; }

	# The iOS half against a Linux half with the same core and mobile, and a mutant of it.
	mkdir "$w/both"
	cp "$rel"/* "$w/both/"
	: > "$w/both/SHA256SUMS"
	python3 -I - "$rel/manifest-ios.json" "$w/ios.json" "$w/both/manifest-ios.json" "$w/linux.json" "$w/linux-bad.json" <<-'PY'
		import json, sys
		src, ios, both, linux, bad = sys.argv[1:]
		m = json.load(open(src))
		m["commit"] = "0" * 40  # the release check refuses a dirty tree
		for p in (ios, both):
		    json.dump(m, open(p, "w"))
		m["files"] = [f for f in m["files"] if f["name"] != "roc-boink-ios"]
		json.dump(m, open(linux, "w"))
		m["files"][1]["sha256"] = "0" * 64
		json.dump(m, open(bad, "w"))
	PY
	mv "$w/ios.json" "$w/both/manifest-ios.json"
	scripts/release-check-macos.sh "$w/linux.json" "$w/both/manifest-ios.json" "$w/both" >&2 || { echo "[release-ios] FAIL: self-test: release-check-macos.sh of manifest-ios.json"; rc=1; }
	for n in header-ios.roc manifest-ios.json roc-boink-ios-; do
		grep -q " $n" "$w/both/SHA256SUMS" || { echo "[release-ios] FAIL: self-test: SHA256SUMS has no $n"; rc=1; }
	done
	if scripts/release-check-macos.sh "$w/linux-bad.json" "$w/both/manifest-ios.json" 2> "$w/check-bad.log"; then
		echo "[release-ios] FAIL: self-test: release-check-macos.sh passed another mobile bundle"
		rc=1
	else
		grep -q 'roc-boink-mobile sha256' "$w/check-bad.log" || { echo "[release-ios] FAIL: self-test: $(cat "$w/check-bad.log")"; rc=1; }
	fi

	# Mutants of the stage: each must fail check_stage.
	core_url=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["files"][0]["url"])' "$rel/manifest-ios.json")
	check_stage "$top" "$core_url" || die "self-test: the good stage fails its check"
	for m in path-core linux-target no-sim-engine no-device-host swapped-slices no-license-upl no-notices no-ios-sh no-asset no-gpu-lib wgpu-inside no-gpu-text other-template; do
		n=$w/m-$m
		cp -R "$top" "$n"
		case $m in
		path-core) replace "$n/main.roc" "core: \"$core_url\"," 'core: "../../packages/core/main.roc",' ;;
		linux-target) replace "$n/main.roc" 'arm64mac: {' "x64glibc: {
			inputs: [app],
			output: Archive,
		},
		arm64mac: {" ;;
		no-sim-engine) mv "$n/ios/lib/ios-arm64-simulator/libboink_engine.a" "$w/moved-$m" ;;
		no-device-host) mv "$n/ios/lib/ios-arm64/libboink_host.a" "$w/moved-$m" ;;
		swapped-slices) cp "$n/ios/lib/ios-arm64/libboink_host.a" "$n/ios/lib/ios-arm64-simulator/libboink_host.a" ;;
		no-notices) rm "$n/ios/app/licenses/boink.md" ;;
		no-license-upl) mv "$n/LICENSE-UPL" "$w/moved-$m" ;;
		no-ios-sh) mv "$n/ios/ios.sh" "$w/moved-$m" ;;
		no-asset) mv "$n/ios/app/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" "$w/moved-$m" ;;
		no-gpu-lib) mv "$n/ios/lib/ios-arm64/libboink_gpu.a" "$w/moved-$m" ;;
		wgpu-inside) cp "$n/ios/lib/ios-arm64/libboink_gpu.a" "$n/ios/lib/ios-arm64/libwgpu_native.a" ;;
		no-gpu-text) sed -i '/^the text of MIT.txt$/d' "$n/ios/app/licenses/wgpu-native.md" ;;
		other-template) mv "$n/template/src/lib/components/Counter.boink" "$w/moved-$m" ;;
		esac
		if check_stage "$n" "$core_url" 2> "$w/$m.log"; then
			echo "[release-ios] FAIL: self-test: mutant $m passed the stage check"
			rc=1
		else
			echo "[release-ios] self-test: mutant $m fails: $(grep -m1 '^release-ios\|^slice_check' "$w/$m.log")"
		fi
	done
	[ $rc -eq 0 ] || die "self-test failed"
	out=$(ls "$rel"/$NAME-*.tar.zst)
	echo "[release-ios] self-test: pass ($(wc -c < "$out" | tr -d ' ') B platform bundle with fake host libraries)"
}

cmd=${1:-}
case $cmd in
build) build ;;
bundle)
	[ $# -ge 2 ] && [ $# -le 3 ] || die "usage: scripts/release-ios.sh bundle VERSION [OUT_DIR]"
	ios_release "$2" "${3:-dist/ios-$2}"
	;;
check) shift; check "$@" ;;
self-test) self_test ;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2
	exit 2
	;;
esac
