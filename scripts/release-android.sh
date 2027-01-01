#!/usr/bin/env bash
# The Android platform and its vocabulary package as release bundles (experiments/skip-cross-compile
# PLAN.md A8):
#
# | Bundle            | Kind     | From              | Holds |
# |-------------------|----------|-------------------|-------|
# | roc-boink-mobile  | package  | packages/mobile   | the .roc modules (Mobile, MobileAnim), LICENSE |
# | roc-boink-android | platform | platforms/android | main.roc (core by its release URL; x64glibc and arm64glibc: the app as an archive), Host.roc, WebSocket.roc, Worker.roc; android/: apk.sh, engine/libboink_app.map, lib/<abi>/libboink_engine.a, libboink_jni.a, libboink_gpu.a and the libraries of hostlib/media and hostlib/opus (arm64-v8a, x86_64; no debug info), media/ with their licenses, wgpu/ (<abi>/libwgpu_native.so of wgpu-native, THIRD_PARTY_LICENSES.md with every license text in full; apk.sh puts the .so and the list into a GPU app only), include/boink_engine.h and boink_mobile.h, the Gradle host (settings.gradle.kts, gradle.properties, host/app/, host/core/src/main/, host/sockets/); template/; LICENSE, THIRD_PARTY_NOTICES.md, licenses/, LICENSE-APACHE, THIRD_PARTY_LICENSES.md, UPSTREAM.md |
#
# An app names `pf: platform "<roc-boink-android URL>"`, core and `mobile: "<roc-boink-mobile URL>"`
# (`boink new --platform=android`). `boink build --target=arm64glibc` (and x64glibc) makes the app
# archive of each ABI; `sh <roc cache>/<hash>/android/apk.sh apk OUT arm64-v8a=A.a x86_64=B.a` links
# them with the archives of the bundle (NDK clang) and makes OUT/app-debug.apk with Gradle.
#
# As a script (from any directory):
#   scripts/release-android.sh steps
#       the build of the archives, one command a line (tools/zig/zig build -Dgpu android-release;
#       -Dgpu downloads wgpu-native, and its license list needs cargo).
#   scripts/release-android.sh VERSION [RELEASE_DIR]
#       after scripts/release.sh VERSION (RELEASE_DIR, default dist/VERSION) and the steps: stage,
#       check and bundle the two, add their rows to manifest.json and urls.txt, write
#       header-android.roc, make SHA256SUMS again.
#   scripts/release-android.sh self-test
#       a scratch release (core bundled from the checkout, base https://example.invalid/9.9.9), the
#       two bundles into it, then as a user from a fresh Roc cache filled from a local server:
#       `boink new --platform=android --urls` (the bundle's template/), `boink check`, `boink build`
#       for both ABIs, the bundle's android/apk.sh, tests/android/elf_gate.py and apk_check.py
#       (no libwgpu_native.so in the APK). The same for a GPU app (tests/android/gpu_tpl on the
#       URLs): its APK has libwgpu_native.so of each ABI and the license list. Mutants of the
#       stage must fail its check: a path core, an archive missing, an object without BTI, a license file missing, a
#       GPU archive, library or license list missing. Nothing is published.
#
# The checks of a stage before `roc bundle` (android_stage_check): one core, each main.roc names
# core by its release URL, the archives (each object with its BTI note on arm64-v8a), the files
# of apk.sh, the license files, the GPU files.
#
# As a function: source scripts/release-lib.sh and this file, then `release_android VERSION DIR`
# (scripts/release-platforms.sh). It uses the caller's `stage`, `home`, `roc`, `die` and, when
# core is not in the Roc cache of `home`, the local server of DIR. Every name this file defines
# starts with `release_android` or `android_`.

ANDROID_ABIS="arm64-v8a x86_64"
ANDROID_NDK=${ANDROID_NDK_HOME:-${ANDROID_HOME:-/opt/android-sdk}/ndk/27.2.12479018}
ANDROID_TAB=$'\t'

android_steps() { echo "tools/zig/zig build -Dgpu android-release"; }

# android_stage_platform DIR CORE_URL: the platform's files into DIR.
android_stage_platform() {
	local st=$1 core_url=$2 f abi pf=platforms/android
	rm -rf "$st"
	# roc bundle needs targets/ (an Archive target has no input file but the app).
	mkdir -p "$st/android/engine" "$st/android/include" "$st/targets"
	cp $pf/main.roc $pf/Host.roc $pf/WebSocket.roc $pf/Worker.roc $pf/LICENSE-APACHE $pf/THIRD_PARTY_LICENSES.md $pf/NOTICES.md $pf/UPSTREAM.md "$st/"
	replace "$st/main.roc" 'core: "../../packages/core/main.roc",' "core: \"$core_url\","
	cp $pf/apk.sh $pf/settings.gradle.kts $pf/gradle.properties "$st/android/"
	cp $pf/engine/libboink_app.map "$st/android/engine/"
	# The Gradle host: the app module and the sources of core that it compiles (no JVM tests).
	while IFS= read -r f; do
		mkdir -p "$st/android/$(dirname "${f#"$pf/"}")"
		cp "$f" "$st/android/${f#"$pf/"}"
	done < <(git ls-files --others --cached --exclude-standard -- "$pf/host/app" "$pf/host/core/src/main" "$pf/host/sockets" | LC_ALL=C sort)
	mkdir -p "$st/android/media"
	cp hostlib/media/PACKS-LICENSES.md hostlib/media/AUDIO-LICENSES.md "$st/android/media/"
	cp hostlib/opus/LICENSE.md "$st/android/media/OPUS-LICENSE.md"
	cp zig-out/android/include/boink_engine.h packages/mobile/boink_mobile.h "$st/android/include/"
	for abi in $ANDROID_ABIS; do
		mkdir -p "$st/android/lib/$abi"
		for f in libboink_engine.a libboink_jni.a libboink_times.a libboink_gpu.a libboink_media.a libboink_packs.a libboink_audio.a libboink_opus.a; do
			[ -f "zig-out/android/$abi/lib/$f" ] || die "no zig-out/android/$abi/lib/$f ($(android_steps))"
			cp "zig-out/android/$abi/lib/$f" "$st/android/lib/$abi/"
		done
		mkdir -p "$st/android/wgpu/$abi"
		cp "zig-out/android/wgpu/$abi/libwgpu_native.so" "$st/android/wgpu/$abi/" || die "no zig-out/android/wgpu/$abi/libwgpu_native.so ($(android_steps))"
	done
	cp zig-out/android/wgpu/THIRD_PARTY_LICENSES.md "$st/android/wgpu/" || die "no zig-out/android/wgpu/THIRD_PARTY_LICENSES.md ($(android_steps))"
	# RB1: member basenames, deterministic headers, no debug info (build paths), with the NDK's LLVM;
	# the symbols and the notes (BTI) stay.
	chmod -R u+w "$st/android/lib"
	RELEASE_LLVM_BIN=$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin python3 -I scripts/release-normalize.py "$st/android/lib" || die "the archives of $st were not normalized"
	notices "$st"
	stage_template android "$st"
}

# android_stage_check DIR CORE_URL KIND: see the header. KIND: platform or package.
android_stage_check() {
	local st=$1 core_url=$2 bad=0 f abi
	while IFS= read -r f; do
		if grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$f" >&2; then
			echo "release-android: $f names a package by a path (a second core)" >&2
			bad=1
		fi
	done < <(find "$st" -name '*.roc' ! -path '*/template/*' | LC_ALL=C sort)
	grep -qF "core: \"$core_url\"," "$st/main.roc" || { echo "release-android: $st/main.roc does not name core by $core_url" >&2; bad=1; }
	[ -s "$st/LICENSE" ] || { echo "release-android: no LICENSE in $st" >&2; bad=1; }
	if [ "$3" = platform ]; then
		for f in THIRD_PARTY_NOTICES.md NOTICES.md LICENSE-APACHE THIRD_PARTY_LICENSES.md UPSTREAM.md licenses/android-ndk/README.md licenses/android-ndk/bionic-crt-BSD-2-Clause.txt android/apk.sh android/engine/libboink_app.map android/settings.gradle.kts android/host/app/build.gradle.kts android/host/app/src/main/AndroidManifest.xml android/include/boink_engine.h android/wgpu/THIRD_PARTY_LICENSES.md android/media/PACKS-LICENSES.md android/media/AUDIO-LICENSES.md android/media/OPUS-LICENSE.md template/src/app.roc; do
			[ -s "$st/$f" ] || { echo "release-android: no $f in $st" >&2; bad=1; }
		done
		# GPUREL2: each license text that wgpu-native's list names is in the list, in full.
		python3 -I scripts/wgpu_notices.py check "$st/android/wgpu/THIRD_PARTY_LICENSES.md" >&2 || bad=1
		for abi in $ANDROID_ABIS; do
			[ -s "$st/android/wgpu/$abi/libwgpu_native.so" ] || { echo "release-android: no $st/android/wgpu/$abi/libwgpu_native.so" >&2; bad=1; }
			for f in libboink_engine.a libboink_jni.a libboink_times.a libboink_gpu.a libboink_media.a libboink_packs.a libboink_audio.a libboink_opus.a; do
				f=$st/android/lib/$abi/$f
				if [ ! -s "$f" ]; then
					echo "release-android: no $f" >&2
					bad=1
				elif [ "$abi" = arm64-v8a ] && ! "$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" --notes "$f" | awk '/^File: /{n++} /feature: BTI/{b++} END{exit !(n > 0 && n == b)}'; then
					echo "release-android: $f has an object without the BTI property" >&2
					bad=1
				fi
			done
		done
	fi
	[ $bad -eq 0 ]
}

# release_android VERSION DIR: stage, check and bundle roc-boink-mobile and roc-boink-android into
# DIR, with their rows, header-android.roc and SHA256SUMS.
release_android() {
	local version=$1 new base core_url core_file st pkg pf h
	new=$(cd "$2" && pwd) || die "release_android: no release directory $2"
	base=$(python3 -I -c '
import json, sys
m = json.load(open(sys.argv[1]))
if m.get("version") != sys.argv[2]:
    sys.exit("%s is the release %r, not %r" % (sys.argv[1], m.get("version"), sys.argv[2]))
print(m["base_url"].rstrip("/"))
' "$new/manifest.json" "$version") || die "release_android: no manifest of $version in $new (scripts/release.sh $version)"
	core_url=$(url_of roc-boink-core "$new") || die "release_android: $new/urls.txt has no roc-boink-core"
	core_file=${core_url##*/}
	h=${core_file##*-}
	if [ ! -d "$home/.cache/roc/packages/${h%.tar.zst}" ]; then
		[ -n "${serve_port:-}" ] || die "release_android: core is not in the Roc cache of $home and no local server of $new runs (serve_dir)"
		fetch "$home" "$stage" "$core_file" package || die "release_android: cannot fetch $core_file from the local server"
	fi
	# The package: packages/mobile, core by its URL.
	st=$stage/roc-boink-mobile
	mobile_stage "$st" "$core_url"
	android_stage_check "$st" "$core_url" package || die "release_android: the stage of roc-boink-mobile"
	pkg=$(bundle roc-boink-mobile)
	# The platform.
	st=$stage/roc-boink-android
	android_stage_platform "$st" "$core_url"
	android_stage_check "$st" "$core_url" platform || die "release_android: the stage of roc-boink-android"
	pf=$(bundle roc-boink-android)
	echo "[release-android] $pkg: $(stat -c %s "$new/$pkg") B; $pf: $(stat -c %s "$new/$pf") B, $(du -sb --apparent-size "$st" | cut -f1) B expanded" >&2
	dvui_rows "$new" roc-boink-mobile "$pkg" roc-boink-android "$pf"
	cat > "$new/header-android.roc" <<-ROC
		# An app on the Android platform of Boink $version: \`main = App.{ init!, view, ops }\` (a .boink
		# template). \`boink build --target=arm64glibc\` and \`--target=x64glibc\` make the app archives;
		# android/apk.sh of the platform bundle links them and makes the APK.
		# msgpack: "$(msgpack_url)"
		app [Model, main] {
		${ANDROID_TAB}pf: platform "$base/$pf",
		${ANDROID_TAB}core: "$core_url",
		${ANDROID_TAB}mobile: "$base/$pkg",
		${ANDROID_TAB}roc: "$(tr -d ' \n' < .roc-version)",
		}
	ROC
	header_msgpack "$new/header-android.roc" || die "release_android: header-android.roc"
	! grep -nE '^[^#]*: (platform )?"\.{1,2}/' "$new/header-android.roc" >&2 || die "release_android: header-android.roc has a path dependency"
	(cd "$new" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > SHA256SUMS)
}

# android_self_test_gpu WORK REL TDIR BOINK: a GPU app (tests/android/gpu_tpl) with the release's
# URLs in its header, built for both ABIs, then the bundle's apk.sh. Uses the caller's renv.
android_self_test_gpu() {
	local w=$1 rel=$2 tdir=$3 boink=$4 app=$1/gpu-app log abi m rc=0 core mobile pf
	core=$(url_of roc-boink-core "$rel")
	mobile=$(url_of roc-boink-mobile "$rel")
	pf=$(url_of roc-boink-android "$rel")
	rm -rf "$app"
	mkdir -p "$app"
	cp tests/android/gpu_tpl/app.roc tests/android/gpu_tpl/Groups.boink "$app/"
	replace "$app/app.roc" '"../../../packages/core/main.roc"' "\"$core\""
	replace "$app/app.roc" '"../../../packages/mobile/main.roc"' "\"$mobile\""
	replace "$app/app.roc" '"../../../platforms/android/main.roc"' "\"$pf\""
	for abi in arm64 x64; do
		if ! log=$(cd "$app" && "${renv[@]}" timeout 500 "$boink" build --roc=roc "--target=${abi}glibc" "--output=app-$abi.a" app.roc 2>&1); then
			printf '%s\n' "$log" | tail -20 >&2
			echo "[release-android] FAIL: self-test: boink build of the GPU app ($abi)"
			return 1
		fi
	done
	if ! sh "$tdir/android/apk.sh" apk "$w/gpu-apk" arm64-v8a="$app/app-arm64.a" x86_64="$app/app-x64.a"; then
		echo "[release-android] FAIL: self-test: android/apk.sh of the bundle on the GPU app"
		return 1
	fi
	for abi in $ANDROID_ABIS; do
		python3 -I tests/android/elf_gate.py "$w/gpu-apk/$abi/stripped/libboink_app.so" "$abi" "$ANDROID_NDK" 29 --stripped "$ROOT" || rc=1
		cmp -s "$tdir/android/wgpu/$abi/libwgpu_native.so" "$w/gpu-apk/jniLibs/$abi/libwgpu_native.so" || { echo "[release-android] FAIL: self-test: the GPU app did not get the bundle's libwgpu_native.so ($abi)"; rc=1; }
	done
	python3 -I tests/android/apk_check.py "$w/gpu-apk/app-debug.apk" "$w/gpu-apk/jniLibs" "${ANDROID_HOME:-/opt/android-sdk}/build-tools/36.0.0" arm64-v8a,x86_64 || rc=1
	android_apk_wgpu "$w/gpu-apk/app-debug.apk" "lib/arm64-v8a/libwgpu_native.so lib/x86_64/libwgpu_native.so assets/licenses/wgpu-native.md" || rc=1
	android_apk_wgpu "$w/apk/app-debug.apk" "" || rc=1
	android_self_test_gpu_dev "$w" "$tdir" "$boink" || rc=1
	[ $rc -eq 0 ] && echo "[release-android] self-test: the GPU app's APK has libwgpu_native.so of both ABIs and the license list ($(stat -c %s "$w/gpu-apk/app-debug.apk") B); the other app's APK has neither"
	return $rc
}

# android_self_test_gpu_dev WORK TDIR BOINK (GPUREL2): `boink dev` on the GPU app of the bundle's
# URLs, with a fake adb: the bundle's apk.sh links with its libboink_gpu.a, and the dev host APK
# has its wgpu-native and license list. The fake cannot run the Android library; boink ends
# 1 s after build 1. Uses android_self_test_gpu's app and android_self_test's renv.
android_self_test_gpu_dev() {
	local w=$1 tdir=$2 boink=$3 app=$1/gpu-app dev=$1/gpu-device apk
	rm -rf "$dev" "$app/.boink"
	mkdir -p "$dev/data"
	: > "$dev/steps"
	if ! (cd "$app" && env -u WGPU_DIR -u ANDROID_SERIAL XDG_CACHE_HOME="$w/user/.cache" PATH="$w/bin:$PATH" \
		ADB="$ROOT/tests/android/fake_adb.py" FAKE_ADB_DIR="$dev" FAKE_ADB_STEPS="$dev/steps" \
		timeout 500 "$boink" dev --host=android --roc=roc --max-seconds=1 app.roc) > "$w/gpu-dev.log" 2>&1; then
		tail -20 "$w/gpu-dev.log" >&2
		echo "[release-android] FAIL: self-test: boink dev on the GPU app of the bundle"
		return 1
	fi
	apk=$app/.boink/app/android/host/outputs/apk/debug/app-debug.apk
	grep -q 'boink dev: started build 1' "$w/gpu-dev.log" || { tail -20 "$w/gpu-dev.log" >&2; echo "[release-android] FAIL: self-test: boink dev did not start build 1"; return 1; }
	android_apk_wgpu "$apk" "lib/x86_64/libwgpu_native.so assets/licenses/wgpu-native.md" || return 1
	python3 -I -c 'import sys, zipfile; sys.stdout.buffer.write(zipfile.ZipFile(sys.argv[1]).read("assets/licenses/wgpu-native.md"))' "$apk" > "$w/gpu-dev.md" || return 1
	python3 -I scripts/wgpu_notices.py check "$w/gpu-dev.md" || return 1
	grep -aq 'libwgpu_native\.so' "$dev/data/files/boink-dev/libboink_app.so" || { echo "[release-android] FAIL: self-test: boink dev did not link libboink_gpu.a"; return 1; }
	echo "[release-android] self-test: boink dev of the GPU app from the bundle: libboink_gpu.a linked, the dev host APK has wgpu-native and every license text"
}

# android_apk_wgpu APK LIST: the wgpu-native files of APK are exactly LIST.
android_apk_wgpu() {
	local got
	got=$(python3 -I -c 'import sys, zipfile; print(" ".join(sorted(n for n in zipfile.ZipFile(sys.argv[1]).namelist() if "wgpu" in n)))' "$1") || return 1
	[ "$got" = "$(printf '%s\n' $2 | LC_ALL=C sort | xargs)" ] || { echo "[release-android] FAIL: self-test: $1 has the wgpu files '$got', not '$2'"; return 1; }
}

# android_self_test: see the header.
android_self_test() {
	local w=$ROOT/.tmp/release-android/self-test rel core_file p rc=0 log app tdir url h m boink=$ROOT/zig-out/bin/boink
	[ -x "$boink" ] || die "self-test: no $boink (tools/zig/zig build boink)"
	rm -rf "$w"
	mkdir -p "$w/rel" "$w/stage"
	rel=$w/rel
	stage=$w/stage home=$w/home new=$rel
	new_home "$home"
	# A scratch release of scripts/release.sh's shape: core only.
	mkdir "$stage/roc-boink-core"
	cp packages/core/*.roc "$stage/roc-boink-core/"
	notices "$stage/roc-boink-core"
	core_file=$(bundle roc-boink-core)
	python3 -I - "$rel" "$core_file" <<-'PY'
		import hashlib, json, os, sys
		rel, core = sys.argv[1:]
		base = "https://example.invalid/9.9.9"
		data = open(os.path.join(rel, core), "rb").read()
		row = {"name": "roc-boink-core", "kind": "package", "hash": core[len("roc-boink-core-"):-len(".tar.zst")], "file": core,
		       "url": f"{base}/{core}", "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}
		json.dump({"version": "9.9.9", "base_url": base, "files": [row]}, open(os.path.join(rel, "manifest.json"), "w"), indent=2)
		open(os.path.join(rel, "urls.txt"), "w").write(f"roc-boink-core {base}/{core}\n")
	PY
	serve_pid=
	trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true' EXIT
	serve_dir "$rel" "$stage"
	release_android 9.9.9 "$rel"
	kill "$serve_pid" 2> /dev/null || true
	wait "$serve_pid" 2> /dev/null || true
	serve_pid=
	grep -q '^roc-boink-android ' "$rel/urls.txt" && grep -q '^roc-boink-mobile ' "$rel/urls.txt" || die "self-test: no rows of the two bundles in urls.txt"
	echo "[release-android] self-test: urls.txt has roc-boink-android and roc-boink-mobile (KNOWN FAIL android of release-platforms.sh new_check is then a check)"
	# As a user: a fresh Roc cache from a local server of the release, no checkout path.
	RELEASE_NO_SEED=1 new_home "$w/user"
	mkdir -p "$w/serve"
	serve_dir "$rel" "$w/serve"
	fetch_all "$w/user" "$w/serve" "$rel" || die "self-test: cannot fetch the bundles of $rel"
	kill "$serve_pid" 2> /dev/null || true
	wait "$serve_pid" 2> /dev/null || true
	serve_pid=
	url=$(url_of roc-boink-android "$rel")
	h=${url##*-}
	tdir=$w/user/.cache/roc/packages/${h%.tar.zst}
	# No build-machine path in an asset (release-path-scan.py; without zstd: the unpacked bundles).
	local scan=$rel
	if ! command -v zstd > /dev/null; then
		scan=$w/scan
		mkdir -p "$scan"
		for p in roc-boink-android roc-boink-mobile; do
			h=$(url_of "$p" "$rel")
			h=${h##*-}
			tar -czf "$scan/$p.tar.gz" -C "$w/user/.cache/roc/packages/${h%.tar.zst}" .
		done
	fi
	python3 -I scripts/release-path-scan.py "$scan" "$ROOT" || { echo "[release-android] FAIL: self-test: a build path in the bundles"; rc=1; }
	diff -r templates/new/android "$tdir/template" > /dev/null || { echo "[release-android] FAIL: self-test: the bundle's template/ is not templates/new/android"; rc=1; }
	mkdir -p "$w/bin"
	ln -sf "$roc" "$w/bin/roc"
	local -a renv=(env -i PATH="$w/bin:/usr/bin:/bin" HOME="$w/user" XDG_CACHE_HOME="$w/user/.cache" TMPDIR="$TMPDIR")
	app=$w/app
	if ! log=$("${renv[@]}" timeout 120 "$boink" new "$app" --platform=android --urls="$rel/urls.txt" 2>&1); then
		printf '%s\n' "$log" >&2
		die "self-test: boink new --platform=android"
	fi
	python3 -I scripts/boink-new-check.py compare templates/new/android "$app" "$rel/urls.txt" || rc=1
	for p in check "build" "build --target=arm64glibc --output=app-arm64.a" "build --target=x64glibc --output=app-x64.a"; do
		# shellcheck disable=SC2086
		if log=$(cd "$app" && "${renv[@]}" timeout 500 "$boink" $p --roc=roc src/app.roc 2>&1); then
			echo "[release-android] self-test: boink $p of the new app on the URLs passed"
		else
			printf '%s\n' "$log" | tail -20 >&2
			echo "[release-android] FAIL: self-test: boink $p"
			rc=1
		fi
	done
	# The APK from the bundle: its apk.sh, its archives, the app archives of the URLs.
	touch "$w/before-apk"
	if sh "$tdir/android/apk.sh" apk "$w/apk" arm64-v8a="$app/app-arm64.a" x86_64="$app/app-x64.a"; then
		for abi in $ANDROID_ABIS; do
			python3 -I tests/android/elf_gate.py "$w/apk/$abi/stripped/libboink_app.so" "$abi" "$ANDROID_NDK" 29 --stripped "$ROOT" || rc=1
		done
		python3 -I tests/android/apk_check.py "$w/apk/app-debug.apk" "$w/apk/jniLibs" "${ANDROID_HOME:-/opt/android-sdk}/build-tools/36.0.0" arm64-v8a,x86_64 || rc=1
	else
		echo "[release-android] FAIL: self-test: android/apk.sh of the bundle"
		rc=1
	fi
	[ -z "$(find "$tdir" -newer "$w/before-apk" -print -quit)" ] || { echo "[release-android] FAIL: self-test: apk.sh wrote into the Roc cache: $(find "$tdir" -newer "$w/before-apk" | head -3)"; rc=1; }
	android_self_test_gpu "$w" "$rel" "$tdir" "$boink" || rc=1
	# Mutants of the stage: each must fail android_stage_check.
	core_url=$(url_of roc-boink-core "$rel")
	for m in path-core no-archive no-bti no-license no-notices no-gpu-archive no-wgpu no-gpu-license no-gpu-text; do
		rm -rf "$w/m"
		cp -r "$stage/roc-boink-android" "$w/m"
		case $m in
		path-core) replace "$w/m/main.roc" "core: \"$core_url\"," 'core: "../../packages/core/main.roc",' ;;
		no-archive) rm "$w/m/android/lib/x86_64/libboink_jni.a" ;;
		no-bti)
			mkdir "$w/m/o"
			(
				cd "$w/m/o"
				bin=$ANDROID_NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
				"$bin/llvm-ar" x ../android/lib/arm64-v8a/libboink_packs.a
				"$bin/llvm-objcopy" --remove-section=.note.gnu.property image.o
				"$bin/llvm-ar" r ../android/lib/arm64-v8a/libboink_packs.a image.o
			) ;;
		no-license) rm "$w/m/LICENSE-APACHE" ;;
		no-notices) rm "$w/m/NOTICES.md" ;;
		no-gpu-archive) rm "$w/m/android/lib/arm64-v8a/libboink_gpu.a" ;;
		no-wgpu) rm "$w/m/android/wgpu/x86_64/libwgpu_native.so" ;;
		no-gpu-license) rm "$w/m/android/wgpu/THIRD_PARTY_LICENSES.md" ;;
		no-gpu-text) sed -i '/^#### `licenses\/rust\/MIT.txt`$/,+3d' "$w/m/android/wgpu/THIRD_PARTY_LICENSES.md" ;;
		esac
		if android_stage_check "$w/m" "$core_url" platform 2> "$w/m.log"; then
			echo "[release-android] FAIL: self-test: mutant $m passed the stage check"
			rc=1
		else
			echo "[release-android] self-test: mutant $m fails: $(head -1 "$w/m.log")"
		fi
	done
	[ $rc -eq 0 ] || die "self-test failed"
	echo "[release-android] self-test: pass ($(stat -c %s "$rel/${url##*/}") B platform bundle, $(stat -c %s "$w/apk/app-debug.apk") B APK from it)"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	. "$(dirname "$0")/roc-env.sh"
	set -euo pipefail
	shopt -s inherit_errexit
	ROOT=$(cd "$(dirname "$0")/.." && pwd)
	cd "$ROOT"
	export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
	mkdir -p "$TMPDIR" .tmp/release-android
	roc=${ROC:-$ROOT/tools/roc/roc}
	case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
	# shellcheck source=scripts/release-lib.sh
	. scripts/release-lib.sh
	# shellcheck source=scripts/release-dvui.sh
	. scripts/release-dvui.sh
	die() { echo "release-android: $*" >&2; exit 1; }
	cmd=${1:-}
	case $cmd in
	steps) android_steps ;;
	self-test) android_self_test ;;
	[0-9]*.[0-9]*.[0-9]*)
		[[ $cmd =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $cmd is not MAJOR.MINOR.PATCH"
		rel=${2:-dist/$cmd}
		[ -f "$rel/manifest.json" ] || die "no release in $rel (scripts/release.sh $cmd)"
		rel=$(cd "$rel" && pwd)
		stage=$(mktemp -d "$ROOT/.tmp/release-android/stage.XXXXXX")
		home=$stage/home
		serve_pid=
		trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null || true; rm -rf "$stage"' EXIT
		new_home "$home"
		serve_dir "$rel" "$stage"
		release_android "$cmd" "$rel"
		grep '^roc-boink-\(android\|mobile\) ' "$rel/urls.txt"
		;;
	*)
		sed -n '2,/^# starts with/p' "$0" | sed 's/^# \{0,1\}//'
		exit 2
		;;
	esac
fi
