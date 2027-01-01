#!/usr/bin/env bash
# The macOS half of a release: the platform `roc-boink-macos` as one Roc URL bundle, made on
# the Mac (the section `release-bundle` of the Mac job), with the two package bundles it names.
#
#   scripts/release-macos.sh bundle VERSION [OUT_DIR]
#       (Mac, after `scripts/macos.sh host` and `host-check`) OUT_DIR (default
#       dist/macos-VERSION) gets:
#         roc-boink-core-HASH.tar.zst, roc-boink-appkit-HASH.tar.zst   made as
#                               scripts/release.sh makes them (scripts/release-lib.sh bundle)
#         roc-boink-macos-HASH.tar.zst   the platform:
#           main.roc            core named by its release URL; only the target arm64mac
#                               (the Linux test target x64glibc removed)
#           Host.roc, Worker.roc, LICENSE-UPL, THIRD_PARTY_LICENSES.md, UPSTREAM.md
#           targets/arm64mac/   libhost.a (the release build) and the 14 .tbd stubs of the
#                               target's inputs, generated here (below)
#           gpu/                libboink_gpu.dylib, libwgpu_native.dylib, wgpu-native.md (their
#                               license list, every text in full), from GPU_DIR (default
#                               zig-out/macos-gpu: `tools/zig/zig build -Dgpu macos-gpu`, needs
#                               cargo). `boink build` puts them beside a GPU app.
#           media/              arm64mac/libboink_{media,packs,audio,opus}.dylib, PACKS-LICENSES.md, AUDIO-LICENSES.md and OPUS-LICENSE.md, from MEDIA_DIR/aarch64-macos
#                               (default zig-out/media: `tools/zig/zig build macos-media`).
#                               `boink build` puts them beside an app with files, sounds, saves or text.
#           LICENSE, THIRD_PARTY_NOTICES.md, licenses/ (licenses/boink/: the texts for the
#                               Zig code in libhost.a, as zig/boink/licenses/README.md lists)
#         manifest-macos.json   version, commit, run, roc, base_url, and per bundle: name,
#                               kind (package or platform), hash, file, url, sha256, bytes.
#                               scripts/release-check-macos.sh compares it with release.sh's
#                               manifest.json.
#         stubs.txt             the generator's summary of the stubs (install names, sizes,
#                               counts, sha256)
#       The stubs: `nm -g -j -u` and `-U` of libhost.a, then scripts/macos-stub-gen.py
#       --layout reexport --header against the selected SDK (xcrun; the SDK is read only to
#       learn which library exports each name), straight into the stage's targets/arm64mac/.
#       They are never committed and never written by hand. A name in no stub (other than the
#       app's `_roc...`), a stub set other than main.roc's arm64mac inputs, a stub without the
#       licence header, or a Swift symbol no stub exports (scripts/macos-overlay-check.sh)
#       fails the bundle. So does a stage with a .roc that is not the platform's, a path
#       package (a second core), the target x64glibc, a macos-sysroot, or a missing license.
#   scripts/release-macos.sh check OUT_DIR
#       (Mac; release step 6 for macOS) a user's build from the bundles of OUT_DIR: they are
#       served on 127.0.0.1 and fetched into an empty Roc cache by their release URLs (the
#       URLs need not be live), the app of `boink new --platform=macos --urls` with the manifest is
#       made (BN1), counter and todos are copied out with headers naming those URLs and
#       built with `boink build` under `env -i` with DEVELOPER_DIR=/nonexistent,
#       no SDKROOT and PATH=/usr/bin:/bin (no Xcode, no Command Line Tools). Then `otool -L`,
#       the count of SDK or Xcode paths in the binary (must be 0), and a launch with
#       BOINK_TIMING=1 (the release host quits after its first turn: exit 0 and its timing
#       line), for each app. Needs zig-out/bin/boink (`tools/zig/zig build boink`).
#       BOINK=FILE: that boink instead of zig-out/bin/boink. Each app is first `boink check`ed.
#       The app `gpu` (tests/macos/gpu) must get the files of gpu/ beside it, the app `devices`
#       (tests/macos/devices) those of media/ and its assets, the others none.
#       `boink bundle` then makes Devices.app, which must hold them, be signed and start.
#   scripts/release-macos.sh boink-archive DIR [OUT_DIR]
#       the boink that users download for macOS, made on Linux (scripts/release-tools.sh
#       archive-one aarch64-macos; the workflow job boink-macos-archive): DIR holds
#       boink-VERSION-aarch64-macos.tar.gz and its .sha256. The sha256 must match, the archive must
#       hold exactly the files of scripts/release-tools.sh's archives, bin/boink must be an arm64
#       Mach-O whose ad-hoc signature covers every page (scripts/macho-adhoc-check.py). On the
#       Mac also `codesign -v bin/boink`, and its mutant: a copy with `codesign --remove-signature`
#       must fail codesign -v and macho-adhoc-check.py. With OUT_DIR (the bundles of `bundle`):
#       `check OUT_DIR` with that boink, on counter only, and on the Mac
#       scripts/boink-dev-smoke.sh (`boink dev` with no node on PATH).
#   scripts/release-macos.sh boink-archive-self-test
#       (Linux or Mac) boink-archive on an archive of a small Mach-O that zig links for
#       aarch64-macos.15.0 (signed ad hoc as boink is): it must pass, and must fail for a wrong
#       sha256, an extra file, a missing LICENSE, a changed page, no LC_CODE_SIGNATURE.
#   scripts/release-macos.sh host-control
#       the positive control of host-check, on a test build (scripts/macos.sh host test): each
#       pattern of scripts/macos-test-symbols.txt matches there on its own. Then it removes
#       targets/arm64mac and the engine library, so the release host is built fresh.
#   scripts/release-macos.sh host-check
#       platforms/macos/targets/arm64mac/libhost.a is the release build (variant `release`, no
#       symbol of host/test/*.swift, no engine test entry), no object of it has a minos over
#       15.0 (scripts/macos-minos.py), and the Command Line Tools' SDK 15.5 or older exports
#       each undefined _swift_ symbol (scripts/macos-undefined.py): apps run on macOS 15 or
#       later, so the host may not need a newer Swift runtime.
#   scripts/release-macos.sh licenses DIR
#       the license files of the platform bundle into DIR (a missing text fails).
#   scripts/release-macos.sh self-test
#       (Linux or Mac) `bundle` on a fake libhost.a and fake GPU libraries (the real ones need
#       cargo; GPU_DIR names them instead): the nm listings and the fake SDK of
#       tests/macos/stub-probe/ (a `nm` on PATH that prints them), real `roc bundle`. The stage
#       must pass, and the mutants must fail: a name in no stub (end to end), and on copies of
#       the stage a stub missing, an extra stub, a stub without the header, the target
#       x64glibc, a path core, a missing license text, a missing GPU file. Then `boink build`
#       of a GPU app and of another on the stage as the URL bundle (a fake roc, zig-out/bin/boink):
#       only the first gets the libraries.
#
# Needs: tools/roc/roc (ROC), python3; on the Mac nm, xcrun, otool. Bash 3.2 is enough.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"
roc=${ROC:-$ROOT/tools/roc/roc}
case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
PF=platforms/macos
TARGET=$PF/targets/arm64mac
REL=$ROOT/.tmp/macos-release
# The minimum macOS of the host (as scripts/macos.sh SWIFT_TARGET and build.zig `mac`).
MIN_MACOS=15.0
# The newest SDK whose Swift runtime the host may need: that of macOS 15 (CLT 16.4, SDK 15.5).
PROMISED_SDK=15.5
# The boink of `check` (boink-archive sets the archived one).
BOINK=${BOINK:-$ROOT/zig-out/bin/boink}
CLT=${CLT:-/Library/Developer/CommandLineTools}
# The platform bundle's name.
NAME=roc-boink-macos
# The GPU files of the platform bundle, under gpu/ (GPU_DIR has them, the list as THIRD_PARTY_LICENSES.md).
GPU_LIBS="libboink_gpu.dylib libwgpu_native.dylib"
MEDIA_LIB=libboink_media.dylib
PACKS_LIB=libboink_packs.dylib
AUDIO_LIB=libboink_audio.dylib
OPUS_LIB=libboink_opus.dylib
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh

die() { echo "release-macos: $*" >&2; exit 1; }

host_control() {
	local lib=$TARGET/libhost.a variant
	variant=$(cat "$TARGET/variant" 2> /dev/null || echo none)
	[ "$variant" = test ] || die "$lib is the $variant build, not test (scripts/macos.sh host test)"
	scripts/macos-test-symbols.sh control "$lib" || die "a pattern of the test code check is stale, or $lib could not be checked"
	# The test build must not be there when the release host is built, nor its engine library.
	rm -rf "$TARGET" zig-out/lib/libboink_engine.a
	echo "release-macos: host-control: every pattern matches the test build, which is now removed" >&2
}

host_check() {
	local lib=$TARGET/libhost.a variant
	[ -f "$lib" ] || die "no $lib (scripts/macos.sh host)"
	variant=$(cat "$TARGET/variant" 2> /dev/null || echo none)
	[ "$variant" = release ] || die "$lib is the $variant build, not release (scripts/macos.sh host)"
	scripts/macos-test-symbols.sh release "$lib" || die "$lib has test code, or its symbols could not be checked"
	python3 -I scripts/macos-minos.py "$MIN_MACOS" "$lib" >&2 || die "$lib has an object for a newer macOS than $MIN_MACOS"
	mkdir -p "$REL"
	nm "$lib" > "$REL/nm.txt" 2> "$REL/nm.err" || { head -5 "$REL/nm.err" >&2; die "nm $lib failed"; }
	# libSystem and the libraries of main.roc's arm64mac inputs.
	python3 -I scripts/macos-undefined.py "$PROMISED_SDK" "$CLT/SDKs/MacOSX.sdk" "$REL/nm.txt" \
		usr/lib/libSystem.tbd usr/lib/libobjc.tbd usr/lib/swift/libswiftCore.tbd usr/lib/swift/libswiftDispatch.tbd usr/lib/swift/libswiftObjectiveC.tbd \
		System/Library/Frameworks/Foundation.framework/Foundation.tbd >&2 \
		|| die "$lib needs a Swift runtime newer than macOS 15's (SDK $PROMISED_SDK; build the host with Xcode 16.4)"
	echo "release-macos: host-check: $lib is the release build with 0 symbols of the test build" >&2
}

# roc_nightly: the nightly that roc names.
roc_nightly() {
	local v
	v=$("$roc" version) || die "$roc version failed"
	[[ $v =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $v"
	printf '%s\n' "${BASH_REMATCH[0]}"
}

# boink_texts: the license texts of the Zig code, `SOURCE PATH_IN_BUNDLE` a line.
boink_texts() { sed -n 's/^| `\([^`]*\)` | `\([^`]*\)` |.*/\1 \2/p' zig/boink/licenses/README.md; }

# platform_licenses DIR: LICENSE, THIRD_PARTY_NOTICES.md, licenses/ and the texts of the Zig code
# in libhost.a into DIR. A missing text fails.
platform_licenses() {
	local src dest n=0 texts
	texts=$(boink_texts) || die "cannot read zig/boink/licenses/README.md"
	notices "$1"
	while read -r src dest; do
		[ -s "$src" ] || die "no license text $src (for $dest)"
		mkdir -p "$1/$(dirname "$dest")"
		cp "$src" "$1/$dest"
		n=$((n + 1))
	done <<< "$texts"
	[ "$n" -gt 0 ] || die "zig/boink/licenses/README.md lists no file"
	check_licenses "$1"
}

# check_licenses DIR: DIR has each text of the table, unchanged, and the platform's own.
check_licenses() {
	local src dest texts
	texts=$(boink_texts) || die "cannot read zig/boink/licenses/README.md"
	[ -n "$texts" ] || die "zig/boink/licenses/README.md lists no file"
	while read -r src dest; do
		cmp -s "$src" "$1/$dest" || die "the bundle has no $dest, or another text than $src"
	done <<< "$texts"
	for dest in LICENSE THIRD_PARTY_NOTICES.md licenses/boink/zig-LICENSE licenses/boink/musl-COPYRIGHT licenses/boink/llvm-LICENSE.TXT licenses/joy/LICENSE licenses/joy/README.md; do
		[ -s "$1/$dest" ] || die "the bundle has no $dest"
	done
}

# gpu_stage TOP: gpu/ of the platform bundle from GPU_DIR (`zig build -Dgpu macos-gpu`).
gpu_stage() {
	local from=${GPU_DIR:-$ROOT/zig-out/macos-gpu} f
	mkdir -p "$1/gpu"
	for f in $GPU_LIBS; do
		[ -s "$from/$f" ] || die "no $from/$f (tools/zig/zig build -Dgpu macos-gpu, or GPU_DIR)"
		cp "$from/$f" "$1/gpu/"
	done
	[ -s "$from/THIRD_PARTY_LICENSES.md" ] || die "no license list in $from (tools/zig/zig build -Dgpu macos-gpu)"
	cp "$from/THIRD_PARTY_LICENSES.md" "$1/gpu/wgpu-native.md"
}

# check_gpu TOP: the GPU files of the stage: both libraries, each an arm64 dylib with an ad-hoc
# signature over every page (dyld on arm64 needs it), the license list with every text in full.
check_gpu() {
	local f
	for f in $GPU_LIBS; do
		[ -s "$1/gpu/$f" ] || die "the stage has no gpu/$f"
		python3 -I scripts/macho-adhoc-check.py --dylib "$1/gpu/$f" 2> /dev/null || die "gpu/$f is not an arm64 dylib with a good ad-hoc signature"
	done
	[ -s "$1/gpu/wgpu-native.md" ] || die "the stage has no gpu/wgpu-native.md"
	python3 -I scripts/wgpu_notices.py check "$1/gpu/wgpu-native.md" >&2 || die "gpu/wgpu-native.md does not have every license text"
}

# media_stage TOP: media/ of the platform bundle from MEDIA_DIR (`zig build macos-media`), where `boink build` looks.
media_stage() {
	local from=${MEDIA_DIR:-$ROOT/zig-out/media}/aarch64-macos
	mkdir -p "$1/media/arm64mac"
	local f
	for f in $MEDIA_LIB $PACKS_LIB $AUDIO_LIB $OPUS_LIB; do
		[ -s "$from/$f" ] || die "no $from/$f (tools/zig/zig build macos-media, or MEDIA_DIR)"
		cp "$from/$f" "$1/media/arm64mac/"
	done
	cp hostlib/media/PACKS-LICENSES.md hostlib/media/AUDIO-LICENSES.md "$1/media/"
	cp hostlib/opus/LICENSE.md "$1/media/OPUS-LICENSE.md"
}

# check_media TOP: the media libraries of the stage, each an arm64 dylib with an ad-hoc signature over every page, and their license lists.
check_media() {
	local f
	for f in $MEDIA_LIB $PACKS_LIB $AUDIO_LIB $OPUS_LIB; do
		[ -s "$1/media/arm64mac/$f" ] || die "the stage has no media/arm64mac/$f"
		python3 -I scripts/macho-adhoc-check.py --dylib "$1/media/arm64mac/$f" 2> /dev/null || die "media/arm64mac/$f is not an arm64 dylib with a good ad-hoc signature"
	done
	cmp -s $PF/NOTICES.md "$1/NOTICES.md" || die "the stage has no NOTICES.md, or another text than $PF/NOTICES.md"
	cmp -s hostlib/media/PACKS-LICENSES.md "$1/media/PACKS-LICENSES.md" || die "the stage has no media/PACKS-LICENSES.md, or another text than hostlib/media/PACKS-LICENSES.md"
	cmp -s hostlib/media/AUDIO-LICENSES.md "$1/media/AUDIO-LICENSES.md" || die "the stage has no media/AUDIO-LICENSES.md, or another text than hostlib/media/AUDIO-LICENSES.md"
	cmp -s hostlib/opus/LICENSE.md "$1/media/OPUS-LICENSE.md" || die "the stage has no media/OPUS-LICENSE.md, or another text than hostlib/opus/LICENSE.md"
}

# arm64mac_inputs MAIN: the file names of the arm64mac inputs of MAIN (not `app`), one a line.
arm64mac_inputs() {
	python3 -I - "$1" << 'PY'
import re, sys
s = open(sys.argv[1]).read()
m = re.search(r'arm64mac: \{\s*inputs: \[([^\]]*)\]', s)
if not m:
    sys.exit("release-macos: %s has no arm64mac inputs" % sys.argv[1])
names = re.findall(r'"([^"]+)"', m.group(1))
if "libhost.a" not in names:
    sys.exit("release-macos: the arm64mac inputs of %s have no libhost.a" % sys.argv[1])
print("\n".join(names))
PY
}

# stubs LIB SDK DIR LOG: the reexport stubs of LIB into DIR, with the licence header; the
# generator's summary into LOG. Fails when a name other than the app's `_roc...` is in no stub.
stubs() {
	local lib=$1 sdk=$2 dir=$3 log=$4 work left
	work=$(mktemp -d "$REL/nm.XXXXXX")
	nm -g -j -u "$lib" > "$work/undefined" || die "nm -u $lib failed"
	nm -g -j -U "$lib" > "$work/defined" || die "nm -U $lib failed"
	python3 -I scripts/macos-stub-gen.py --sdk "$sdk" --out "$work/gen" --layout reexport --header \
		--undefined "$work/undefined" --defined "$work/defined" > "$work/gen.log" 2>&1 || { cat "$work/gen.log" >&2; die "the stub generator failed"; }
	mkdir -p "$dir"
	cp "$work/gen"/*.tbd "$dir/" || { cat "$work/gen.log" >&2; die "the generator wrote no stub (its summary above)"; }
	cp "$work/gen/stubs.txt" "$log"
	left=$(sed -n '/^not in a stub/,$p' "$log" | sed 1d | grep -v '^  _roc' || true)
	rm -rf "$work"
	[ -z "$left" ] || { printf '%s\n' "$left" >&2; die "libhost.a references names that no stub has (above): the arm64mac inputs miss a library"; }
}

# check_stage DIR CORE_URL: the platform stage. Its .roc files are the platform's three (and template/, which is templates/new/macos); main.roc
# names core by CORE_URL and no package by a path; its only target is arm64mac, whose every input
# is in targets/arm64mac/, whose .tbd files are exactly those inputs, each with the licence
# header; no macos-sysroot; the licenses.
check_stage() {
	local top=$1 core_url=$2 want got f inputs tbds
	want=$(printf '%s\n' Host.roc Worker.roc main.roc)
	got=$(cd "$top" && find . -name '*.roc' ! -path './template/*' | sed 's#^\./##' | LC_ALL=C sort)
	[ "$got" = "$want" ] || { printf '%s\n' "$got" >&2; die "the stage has .roc files other than main.roc, Host.roc and Worker.roc (above)"; }
	diff -r templates/new/macos "$top/template" > /dev/null 2>&1 || die "the stage's template/ is not templates/new/macos (boink new)"
	grep -qF "core: \"$core_url\"," "$top/main.roc" || die "the stage's main.roc does not name core by $core_url"
	! grep -nE '^[^#]*: "\.{1,2}/' "$top/main.roc" >&2 || die "the stage's main.roc names a package by a path (a second core)"
	! grep -nE '^[[:space:]]*(x64glibc|arm64glibc|x64mac|x64mingw|wasm32)[[:space:]]*:' "$top/main.roc" >&2 || die "the stage's main.roc keeps a target other than arm64mac"
	[ -z "$(cd "$top" && find . -name macos-sysroot)" ] || die "the stage has a macos-sysroot"
	inputs=$(arm64mac_inputs "$top/main.roc") || die "cannot read the arm64mac inputs"
	for f in $inputs; do
		[ -s "$top/targets/arm64mac/$f" ] || die "the stage has no targets/arm64mac/$f (an input of arm64mac)"
	done
	want=$(printf '%s\n' $inputs | grep '\.tbd$' | LC_ALL=C sort)
	tbds=$(cd "$top" && find . -name '*.tbd' | sed 's#^\./targets/arm64mac/##' | LC_ALL=C sort)
	[ "$tbds" = "$want" ] || { diff <(echo "$want") <(echo "$tbds") >&2 || true; die "the stubs of the stage are not the .tbd inputs of arm64mac (< inputs, > stubs)"; }
	for f in $tbds; do
		[ "$(head -1 "$top/targets/arm64mac/$f")" = '--- !tapi-tbd' ] || die "targets/arm64mac/$f does not start with --- !tapi-tbd"
		grep -q '^# Generated by scripts/macos-stub-gen.py' "$top/targets/arm64mac/$f" || die "targets/arm64mac/$f has no licence header"
	done
	check_licenses "$top"
	check_gpu "$top"
	check_media "$top"
}

# stage_platform TOP CORE_URL LIB: the platform bundle's tree in TOP, with LIB as its libhost.a
# (no stubs yet).
stage_platform() {
	local top=$1 core_url=$2 lib=$3
	rm -rf "$top"
	mkdir -p "$top/targets/arm64mac"
	cp $PF/main.roc $PF/Host.roc $PF/Worker.roc $PF/LICENSE-UPL $PF/THIRD_PARTY_LICENSES.md $PF/NOTICES.md $PF/UPSTREAM.md "$top/"
	replace "$top/main.roc" 'core: "../../packages/core/main.roc",' "core: \"$core_url\","
	# The Linux test target (an archive linked with engine/linux_host.zig) is the repository's.
	replace "$top/main.roc" '		# The Linux test target (decision O1, step M0): the app alone as an archive. `zig
		# build macos-linux-test` links it with the Linux test host (`engine/linux_host.zig`:
		# the same engine adapter with a recording sink instead of the Swift host).
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
' ''
	cp "$lib" "$top/targets/arm64mac/libhost.a"
	# RB1: the staged copy only (never what links): deterministic ar headers, no debug info (paths).
	python3 -I scripts/release-normalize.py "$top/targets" || die "the staged libhost.a was not normalized"
	platform_licenses "$top"
	gpu_stage "$top"
	media_stage "$top"
	stage_template macos "$top"
}

# macos_release VERSION OUT: the macOS half of a release into OUT (see `bundle` above). The one
# entry point of the macOS bundles, for a release script that joins the platforms. Uses LIB (the
# host, default targets/arm64mac/libhost.a after host_check), MACOS_SDK (default xcrun's) and
# SKIP_HOST_CHECK (self-test only).
macos_release() {
	local version=$1 out=$2 lib=${LIB:-$ROOT/$TARGET/libhost.a} sdk=${MACOS_SDK:-}
	[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
	local base=${BASE_URL:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
	base=${base%/}
	# Early: a dirty tree fails in seconds (checked again before the manifest).
	[ "$(git -C "$ROOT" rev-parse HEAD 2> /dev/null || echo unknown)" = unknown ] || release_guard "$ROOT" > /dev/null || die "the tree is dirty"
	[ "${SKIP_HOST_CHECK:-}" = 1 ] || host_check
	[ -f "$lib" ] || die "no $lib"
	[ -n "$sdk" ] || sdk=$(xcrun --sdk macosx --show-sdk-path) || die "no SDK to read the libraries' exports from (xcrun)"
	python3 -I scripts/licenses-check.py || die "the license files do not agree with the tree"

	mkdir -p "$out" "$REL"
	out=$(cd "$out" && pwd)
	rm -f "$out"/roc-boink-core-*.tar.zst "$out"/roc-boink-appkit-*.tar.zst "$out/$NAME"-*.tar.zst "$out/manifest-macos.json" "$out/stubs.txt"
	# release-lib.sh's bundle() reads stage, new, home.
	stage=$(mktemp -d "$REL/work.XXXXXX")
	new=$out
	home=$stage/home
	serve_pid=
	# shellcheck disable=SC2064
	trap "[ -z \"\$serve_pid\" ] || { kill \"\$serve_pid\" && wait \"\$serve_pid\"; } 2> /dev/null || true; rm -rf '$stage'" EXIT
	new_home "$home"
	mkdir "$stage/serve"
	serve_dir "$stage/serve" "$stage"

	# The two packages, as scripts/release.sh makes them.
	local core_file appkit_file platform_file
	mkdir "$stage/roc-boink-core"
	cp packages/core/*.roc "$stage/roc-boink-core/"
	notices "$stage/roc-boink-core"
	core_file=$(bundle roc-boink-core)
	cp "$out/$core_file" "$stage/serve/"
	fetch "$home" "$stage" "$core_file" package || die "cannot fetch $core_file"
	mkdir "$stage/roc-boink-appkit"
	cp packages/macos/*.roc "$stage/roc-boink-appkit/"
	notices "$stage/roc-boink-appkit"
	replace "$stage/roc-boink-appkit/main.roc" 'core: "../core/main.roc"' "core: \"$base/$core_file\""
	appkit_file=$(bundle roc-boink-appkit)

	# The platform: libhost.a, its stubs (generated now), the checks, the bundle.
	local top=$stage/$NAME
	stage_platform "$top" "$base/$core_file" "$lib"
	stubs "$lib" "$sdk" "$top/targets/arm64mac" "$out/stubs.txt"
	scripts/macos-overlay-check.sh "$top/targets/arm64mac/libhost.a" "$top/targets/arm64mac" >&2 || die "the overlay check of the stubs failed"
	check_stage "$top" "$base/$core_file"
	platform_file=$(bundle "$NAME")
	# The last stage stays for a look (the self-test reads it).
	rm -rf "${REL:?}/$NAME"
	cp -R "$top" "$REL/$NAME"

	local commit nightly
	nightly=$(roc_nightly)
	commit=$(git rev-parse HEAD 2> /dev/null) || commit=unknown
	[ "$commit" = unknown ] || commit+=$(release_guard "$ROOT") || die "the tree is dirty"
	python3 -I - "$out" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$core_file" "$appkit_file" "$platform_file" << 'PY'
import hashlib, json, os, sys
out, version, commit, run, roc, base, core, appkit, platform = sys.argv[1:]
files = []
for name, kind, file in (("roc-boink-core", "package", core), ("roc-boink-appkit", "package", appkit), ("roc-boink-macos", "platform", platform)):
    data = open(os.path.join(out, file), "rb").read()
    files.append({"name": name, "kind": kind, "hash": file[len(name) + 1:-len(".tar.zst")], "file": file,
                  "url": base + "/" + file, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
with open(os.path.join(out, "manifest-macos.json"), "w") as f:
    json.dump({"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": files}, f, indent=2)
    f.write("\n")
PY
	echo "release-macos: the platform bundle's files:" >&2
	(cd "$top" && find . -type f | sed 's#^\./##' | LC_ALL=C sort | while IFS= read -r f; do printf '%9s  %s\n' "$(wc -c < "$f" | tr -d ' ')" "$f"; done) >&2
	echo "release-macos: $out: $core_file, $appkit_file, $platform_file ($(wc -c < "$out/$platform_file" | tr -d ' ') B), manifest-macos.json" >&2
	kill "$serve_pid" 2> /dev/null && wait "$serve_pid" 2> /dev/null || true
	serve_pid=
}

# url_in OUT NAME: the release URL of NAME in OUT/manifest-macos.json.
url_in() { python3 -I -c 'import json, sys; print([f["url"] for f in json.load(open(sys.argv[1]))["files"] if f["name"] == sys.argv[2]][0])' "$1/manifest-macos.json" "$2"; }

# check OUT: release step 6 for macOS (see the header).
check() {
	[ $# -ge 1 ] && [ -f "$1/manifest-macos.json" ] || die "usage: scripts/release-macos.sh check OUT_DIR [APP...] (with manifest-macos.json)"
	local out work home app exe code=0 n f core_url appkit_url pf_url apps
	out=$(cd "$1" && pwd)
	shift
	apps=${*:-counter todos new gpu devices}
	CHECK_OUT=$out
	[ -x "$BOINK" ] || die "no $BOINK (tools/zig/zig build boink)"
	mkdir -p "$REL"
	work=$(mktemp -d "$REL/check.XXXXXX")
	home=$work/home
	serve_pid=
	# shellcheck disable=SC2064
	trap "[ -z \"\$serve_pid\" ] || { kill \"\$serve_pid\" && wait \"\$serve_pid\"; } 2> /dev/null || true" EXIT
	serve_dir "$out" "$work"
	RELEASE_NO_SEED=1 new_home "$home"
	for n in roc-boink-core roc-boink-appkit roc-boink-macos; do
		f=$(python3 -I -c 'import json, sys; print(*[(x["file"], x["kind"]) for x in json.load(open(sys.argv[1]))["files"] if x["name"] == sys.argv[2]][0])' "$out/manifest-macos.json" "$n") || die "manifest-macos.json has no $n"
		fetch "$home" "$work" ${f% *} ${f#* } || die "cannot fetch ${f% *}"
		echo "release-macos: check: ${f% *} (${f#* }) in the empty Roc cache" >&2
	done
	kill "$serve_pid" 2> /dev/null && wait "$serve_pid" 2> /dev/null || true
	serve_pid=
	core_url=$(url_in "$out" roc-boink-core)
	appkit_url=$(url_in "$out" roc-boink-appkit)
	pf_url=$(url_in "$out" roc-boink-macos)
	mkdir -p "$work/tmp"
	local a
	for a in $apps; do
		check_app "$work" "$home" "$a" "$core_url" "$appkit_url" "$pf_url"
	done
	echo "release-macos: check: pass ($apps checked and built by $BOINK from the bundle URLs with no SDK, 0 SDK paths, launched)" >&2
}

# check_app WORK HOME APP CORE_URL APPKIT_URL PF_URL: examples/macos/APP copied out with a header
# naming the URLs (APP `new`: the app of `boink new --platform=macos --urls manifest-macos.json`), built with no SDK, its load commands and SDK paths checked, launched.
check_app() {
	# Each app's program in its own directory: its libraries go beside it.
	local work=$1 home=$2 name=$3 app=$1/$3 exe=$1/$3.bin/$3.exe code=0 n src=examples/macos/$3 f
	case $name in gpu | devices) src=tests/macos/$name ;; esac
	mkdir -p "$(dirname "$exe")"
	# The app file under $app: `boink new` makes a project with the app in src/.
	local app_file=app.roc
	if [ "$name" = new ]; then
		app_file=src/app.roc
		# BN1: `boink new --platform=macos` with the run's manifest-macos.json; the app must be
		# templates/new/macos with only its placeholders replaced.
		"$BOINK" new "$app" --platform=macos --urls="$CHECK_OUT/manifest-macos.json" >&2 || die "check: boink new --platform=macos failed"
		python3 -I scripts/boink-new-check.py compare templates/new/macos "$app" "$CHECK_OUT/manifest-macos.json" >&2 || die "check: the boink new app is not the template with its placeholders replaced"
	else
		mkdir -p "$app"
		cp "$src"/app.roc "$src"/*.boink "$app/"
		[ ! -d "$src/assets" ] || cp -R "$src/assets" "$app/"
		replace "$app/app.roc" 'core: "../../../packages/core/main.roc",' "core: \"$4\","
		replace "$app/app.roc" 'macos: "../../../packages/macos/main.roc",' "macos: \"$5\","
		replace "$app/app.roc" 'pf: platform "../../../platforms/macos/main.roc",' "pf: platform \"$6\","
	fi
	sed -n '1,5p' "$app/$app_file" >&2
	# No Xcode and no Command Line Tools: xcrun fails here, and roc links with its own lld, the
	# bundle's stubs and its own libSystem.tbd. At most 300 s (macOS has no timeout(1)).
	# boink reads the platform from the bundle's name in the URL (roc-boink-macos-HASH.tar.zst).
	(cd "$app" && env -i HOME="$home" XDG_CACHE_HOME="$home/.cache" PATH=/usr/bin:/bin DEVELOPER_DIR=/nonexistent TMPDIR="$work/tmp" ROC="$roc" \
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 300 "$BOINK" check "$app_file") >&2 || code=$?
	[ $code = 0 ] || die "check: boink check of $name from the bundles with no SDK failed (exit $code)"
	echo "release-macos: check: boink check of $name passed" >&2
	(cd "$app" && env -i HOME="$home" XDG_CACHE_HOME="$home/.cache" PATH=/usr/bin:/bin DEVELOPER_DIR=/nonexistent TMPDIR="$work/tmp" ROC="$roc" \
		sh -c 'echo "xcrun --show-sdk-path here: $(xcrun --show-sdk-path 2>&1 | head -1)"; exec "$@"' sh \
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 300 "$BOINK" build --output="$exe" "$app_file") >&2 || code=$?
	[ $code = 0 ] && [ -x "$exe" ] || die "check: $name did not build from the bundles with no SDK (exit $code)"
	[ -s "$(dirname "$exe")/licenses/boink.md" ] || die "check: $name has no licenses/boink.md beside it"
	for f in $GPU_LIBS licenses/wgpu-native.md; do
		if [ "$name" = gpu ]; then
			[ -s "$(dirname "$exe")/$f" ] || die "check: $name uses core GpuDevice: no $f beside it"
		else
			[ ! -e "$(dirname "$exe")/$f" ] || die "check: $name has no GPU, but $f is beside it"
		fi
	done
	if [ "$name" = gpu ]; then
		for f in $GPU_LIBS; do
			codesign -v "$(dirname "$exe")/$f" || die "check: $name: codesign -v $f failed"
		done
		echo "release-macos: check: $name: the GPU libraries and licenses/wgpu-native.md are beside it" >&2
	else
		echo "release-macos: check: $name: no GPU file beside it" >&2
	fi
	for f in $MEDIA_LIB $PACKS_LIB licenses/boink-packs.md $AUDIO_LIB licenses/boink-audio.md assets; do
		if [ "$name" = devices ]; then
			[ -e "$(dirname "$exe")/$f" ] || die "check: $name uses libboink_media: no $f beside it"
		else
			[ ! -e "$(dirname "$exe")/$f" ] || die "check: $name does not use libboink_media, but $f is beside it"
		fi
	done
	for f in $OPUS_LIB licenses/boink-opus.md; do
		[ ! -e "$(dirname "$exe")/$f" ] || die "check: $name has no Opus sound, but $f is beside it"
	done
	[ "$name" != devices ] || codesign -v "$(dirname "$exe")/$MEDIA_LIB" "$(dirname "$exe")/$PACKS_LIB" "$(dirname "$exe")/$AUDIO_LIB" || die "check: $name: codesign -v $MEDIA_LIB $PACKS_LIB $AUDIO_LIB failed"
	echo "release-macos: check: $name linked with no SDK, $(wc -c < "$exe" | tr -d ' ') B, $(file -b "$exe")" >&2
	echo "release-macos: check: $name otool -L" >&2
	otool -L "$exe" >&2
	! otool -L "$exe" | sed 1d | grep -vE '^[[:space:]]+/(usr/lib|System/Library)/' >&2 || die "check: $name: a load command names a library outside /usr/lib and /System/Library"
	n=$(strings -a "$exe" | grep -c -e '/Applications/Xcode' -e 'MacOSX[0-9.]*\.sdk' -e 'CommandLineTools' || true)
	echo "release-macos: check: $name SDK or Xcode paths in the binary: $n" >&2
	[ "$n" = 0 ] || die "check: $name names an SDK or Xcode path"
	code=0
	(cd "$work" && BOINK_TIMING=1 perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 60 "$exe" > "$name.timing.out" 2> "$name.timing.err") || code=$?
	sed -n '1,40s/^/  /p' "$work/$name.timing.err" >&2
	[ $code = 0 ] || die "check: $name: the launch exits $code"
	grep -q '^boink-timing:' "$work/$name.timing.err" || die "check: $name: the launch has no boink-timing line"
	[ "$name" != devices ] || check_bundle "$work" "$home" "$app"
}

# check_bundle WORK HOME APP: `boink bundle` of the app from the bundle URLs, with the tools of macOS alone:
# the libraries in Frameworks, the licence list and the assets in Resources, the signature, a launch.
check_bundle() {
	local work=$1 home=$2 app=$3 b=$3/Devices.app code=0 f
	(cd "$app" && env -i HOME="$home" XDG_CACHE_HOME="$home/.cache" PATH=/usr/bin:/bin DEVELOPER_DIR=/nonexistent TMPDIR="$work/tmp" ROC="$roc" \
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 300 "$BOINK" bundle --name=Devices app.roc) >&2 || code=$?
	[ $code = 0 ] || die "check: boink bundle of devices from the bundles with no SDK failed (exit $code)"
	for f in MacOS/Devices "Frameworks/$MEDIA_LIB" "Frameworks/$PACKS_LIB" "Frameworks/$AUDIO_LIB" Resources/licenses/boink.md Resources/licenses/boink-packs.md Resources/licenses/boink-audio.md; do
		[ -s "$b/Contents/$f" ] || die "check: boink bundle: no Contents/$f"
	done
	diff -r "$app/assets" "$b/Contents/Resources/assets" >&2 || die "check: boink bundle: the assets differ"
	codesign --verify --strict --verbose=2 "$b" >&2 || die "check: boink bundle: the signature does not hold"
	(cd "$work" && BOINK_TIMING=1 perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 60 "$b/Contents/MacOS/Devices" 2> bundle.timing.err) || code=$?
	sed -n '1,40s/^/  /p' "$work/bundle.timing.err" >&2
	[ $code = 0 ] && grep -q '^boink-timing:' "$work/bundle.timing.err" || die "check: boink bundle: the launch exits $code"
	echo "release-macos: check: boink bundle of devices: its library, licence list, assets and signature are good, and it starts" >&2
}

# self_test: macos_release on a fake host (see the header), then the mutants: one end to end (a
# name in no stub), the others on copies of the passing stage (check_stage in a subshell).
self_test() {
	local w=$REL/self-test/x-u-y fx=$ROOT/tests/macos/stub-probe core_url m
	rc=0
	# x-u-y: a work path with `-u` in it, so that the fake nm tells `-u` from `-U` by its
	# flags, not by a substring of the library's path.
	rm -rf "$w"
	mkdir -p "$w/bin"
	# The listings: the fixture's, less the name only Metal (no input of arm64mac) has, plus one of
	# libswiftObjectiveC, so that each of the 14 inputs has a referenced name.
	grep -v '^_FakeMTLCreateSystemDefaultDevice$' "$fx/libhost.undefined" > "$w/undefined"
	echo '_$s10ObjectiveCfake_unused' >> "$w/undefined"
	{
		echo '#!/bin/sh'
		echo '# nm of the self-test: the fixture listings (-u: NM_UNDEFINED or the 14-library one, -U: the defined).'
		echo 'case " $* " in'
		echo "*' -u '*) cat \"\${NM_UNDEFINED:-$w/undefined}\" ;;"
		echo "*' -U '*) cat \"$fx/libhost.defined\" ;;"
		echo '*) echo "fake nm: $*" >&2; exit 2 ;;'
		echo 'esac'
	} > "$w/bin/nm"
	chmod +x "$w/bin/nm"
	# A real archive of one aarch64 Mach-O object with debug info (it must shrink), so that release-normalize.py (in stage_platform) reads it.
	printf 'export fn boink_self_test() u32 { return 7; }\n' > "$w/fake.zig"
	"${ZIG:-$ROOT/tools/zig/zig}" build-obj -target aarch64-macos.15.0 -O Debug --cache-dir "$w/zc" --global-cache-dir "$w/zg" -femit-bin="$w/fake.o" "$w/fake.zig" || die "self-test: zig did not build the fake object"
	"${ZIG:-$ROOT/tools/zig/zig}" ar rc "$w/libhost.a" "$w/fake.o" || die "self-test: zig ar failed"
	# Fake GPU libraries (the real ones need wgpu-native and cargo), signed by zig's linker.
	local gpu=$w/gpu f
	mkdir -p "$gpu/texts"
	for f in $GPU_LIBS; do
		"${ZIG:-$ROOT/tools/zig/zig}" build-lib -dynamic -fstrip -target aarch64-macos.15.0 --cache-dir "$w/zc" --global-cache-dir "$w/zg" -femit-bin="$gpu/$f" "$w/fake.zig" || die "self-test: zig did not build the fake $f"
	done
	for f in COPYRIGHT-library.html Apache-2.0.txt MIT.txt; do echo "fake $f" > "$gpu/texts/$f"; done
	{ echo '# fake wgpu-native licenses'; echo; python3 -I scripts/wgpu_notices.py section "$gpu/texts"; } > "$gpu/THIRD_PARTY_LICENSES.md"
	export GPU_DIR=$gpu MEDIA_DIR=$w/media
	mkdir -p "$MEDIA_DIR/aarch64-macos"
	"${ZIG:-$ROOT/tools/zig/zig}" build-lib -dynamic -fstrip -target aarch64-macos.15.0 --cache-dir "$w/zc" --global-cache-dir "$w/zg" -femit-bin="$MEDIA_DIR/aarch64-macos/$MEDIA_LIB" "$w/fake.zig" || die "self-test: zig did not build the fake $MEDIA_LIB"
	for f in $AUDIO_LIB $OPUS_LIB; do cp "$MEDIA_DIR/aarch64-macos/$MEDIA_LIB" "$MEDIA_DIR/aarch64-macos/$f"; done
	# `boink build` takes only a packs library that names the formats of this boink.
	cp hostlib/pack/formats.zig "$w/formats.zig"
	printf 'const mark = @import("formats.zig").mark;\nexport const boink_packs_formats: [mark.len:0]u8 = mark.*;\n' > "$w/fake_packs.zig"
	"${ZIG:-$ROOT/tools/zig/zig}" build-lib -dynamic -fstrip -target aarch64-macos.15.0 --cache-dir "$w/zc" --global-cache-dir "$w/zg" -femit-bin="$MEDIA_DIR/aarch64-macos/$PACKS_LIB" "$w/fake_packs.zig" || die "self-test: zig did not build the fake $PACKS_LIB"
	m=$(sha256sum "$w/libhost.a")
	run_case stage pass
	[ "$(sha256sum "$w/libhost.a")" = "$m" ] || { echo "release-macos: self-test FAIL: the normalizer changed LIB, not only the staged copy"; rc=1; }
	cmp -s "$w/libhost.a" "$REL/$NAME/targets/arm64mac/libhost.a" && { echo "release-macos: self-test FAIL: the staged libhost.a was not normalized"; rc=1; }
	[ -d "$REL/$NAME" ] && [ -f "$w/out-stage/manifest-macos.json" ] || { echo "release-macos: self-test FAIL: no stage or manifest"; exit 1; }
	cp -R "$REL/$NAME" "$w/stage"
	python3 -I -c 'import json, sys; m = json.load(open(sys.argv[1])); print("manifest-macos.json:", [(f["name"], f["kind"], f["bytes"]) for f in m["files"]])' "$w/out-stage/manifest-macos.json"
	grep -E '^ +[0-9]+  ' "$w/stage.log"
	echo "the stage's main.roc targets:"
	sed -n '/^	targets: {/,/^	}/p' "$w/stage/main.roc"
	core_url=https://example.invalid/9.9.9/$(cd "$w/out-stage" && ls roc-boink-core-*.tar.zst)
	run_case name-in-no-stub fail NM_UNDEFINED="$fx/libhost.undefined"
	for m in stub-missing extra-stub no-header x64glibc path-core no-license no-template no-gpu-lib no-wgpu no-gpu-license no-rust-text no-media-lib no-packs-lib no-audio-lib no-audio-license no-notices no-opus-lib no-opus-license no-media-sign no-packs-license; do
		rm -rf "$w/m"
		cp -R "$w/stage" "$w/m"
		case $m in
		stub-missing)
			rm "$w/m/targets/arm64mac/QuartzCore.tbd"
			mutant $m "no targets/arm64mac/QuartzCore.tbd"
			;;
		extra-stub)
			cp "$w/m/targets/arm64mac/AppKit.tbd" "$w/m/targets/arm64mac/Metal.tbd"
			mutant $m "are not the .tbd inputs of arm64mac"
			;;
		no-header)
			grep -v '^#' "$w/stage/targets/arm64mac/AppKit.tbd" > "$w/m/targets/arm64mac/AppKit.tbd"
			mutant $m "AppKit.tbd has no licence header"
			;;
		x64glibc)
			replace "$w/m/main.roc" '	targets: {' '	targets: {
		x64glibc: {
			inputs: [app],
			output: Archive,
		},'
			mutant $m "keeps a target other than arm64mac"
			;;
		path-core)
			replace "$w/m/main.roc" "core: \"$core_url\"," 'core: "../../packages/core/main.roc",'
			mutant $m "does not name core by"
			;;
		no-notices)
			rm "$w/m/NOTICES.md"
			mutant $m "no NOTICES.md"
			;;
		no-license)
			rm "$w/m/licenses/boink/llvm-LICENSE.TXT"
			mutant $m "licenses/boink/llvm-LICENSE.TXT"
			;;
		no-template)
			rm "$w/m/template/src/lib/components/Counter.boink"
			mutant $m "template/ is not templates/new/macos"
			;;
		no-gpu-lib)
			rm "$w/m/gpu/libboink_gpu.dylib"
			mutant $m "no gpu/libboink_gpu.dylib"
			;;
		no-wgpu)
			rm "$w/m/gpu/libwgpu_native.dylib"
			mutant $m "no gpu/libwgpu_native.dylib"
			;;
		no-gpu-license)
			rm "$w/m/gpu/wgpu-native.md"
			mutant $m "no gpu/wgpu-native.md"
			;;
		no-rust-text)
			sed '/^#### `licenses\/rust\/MIT.txt`$/,+3d' "$w/stage/gpu/wgpu-native.md" > "$w/m/gpu/wgpu-native.md"
			mutant $m "gpu/wgpu-native.md does not have every license text"
			;;
		no-media-lib)
			rm "$w/m/media/arm64mac/$MEDIA_LIB"
			mutant $m "no media/arm64mac/$MEDIA_LIB"
			;;
		no-packs-lib)
			rm "$w/m/media/arm64mac/$PACKS_LIB"
			mutant $m "no media/arm64mac/$PACKS_LIB"
			;;
		no-audio-lib)
			rm "$w/m/media/arm64mac/$AUDIO_LIB"
			mutant $m "no media/arm64mac/$AUDIO_LIB"
			;;
		no-audio-license)
			rm "$w/m/media/AUDIO-LICENSES.md"
			mutant $m "no media/AUDIO-LICENSES.md"
			;;
		no-opus-lib)
			rm "$w/m/media/arm64mac/$OPUS_LIB"
			mutant $m "no media/arm64mac/$OPUS_LIB"
			;;
		no-opus-license)
			rm "$w/m/media/OPUS-LICENSE.md"
			mutant $m "no media/OPUS-LICENSE.md"
			;;
		no-media-sign)
			echo 'not a dylib' > "$w/m/media/arm64mac/$MEDIA_LIB"
			mutant $m "$MEDIA_LIB is not an arm64 dylib with a good ad-hoc signature"
			;;
		no-packs-license)
			rm "$w/m/media/PACKS-LICENSES.md"
			mutant $m "no media/PACKS-LICENSES.md"
			;;
		esac
	done
	boink_gpu_case
	[ $rc = 0 ] || exit 1
	echo "release-macos: self-test ok (the stage passes; a name in no stub, a stub missing or extra, no header, x64glibc, a path core, a missing license, a changed template/, a missing GPU or media file: each fails; boink build puts the GPU libraries beside a GPU app only, and each media library beside an app that uses it)"
}

# boink_gpu_case: `boink build` on the stage as the URL platform bundle in a Roc cache. The roc
# is fake (it writes a Mach-O magic, with the GpuDevice mark for gpu.roc and a media mark for media.roc), so it needs no host.
boink_gpu_case() {
	local w=$REL/self-test/x-u-y url hash pkg app got
	[ -x "$BOINK" ] || die "self-test: no $BOINK (tools/zig/zig build boink)"
	url=$(url_in "$w/out-stage" "$NAME")
	hash=${url##*-}
	hash=${hash%.tar.zst}
	pkg=$w/cache/roc/packages/$hash
	mkdir -p "$(dirname "$pkg")"
	cp -R "$w/stage" "$pkg"
	{
		echo '#!/bin/sh'
		echo 'out=; app=; for a in "$@"; do case $a in --output=*) out=${a#--output=} ;; *.roc) app=$a ;; esac; done'
		echo '[ -n "$out" ] || { out=${app##*/}; out=${out%.roc}; }'
		printf '%s\n' 'case $app in *gpu.roc) printf "\317\372\355\376 boink:core.GpuDevice.open!" > "$out" ;; *audio.roc|*opus.roc) printf "\317\372\355\376 boink:core.Audio.open!.media" > "$out" ;; *media.roc) printf "\317\372\355\376 boink:core.Saves.libmedia" > "$out" ;; *packs.roc) printf "\317\372\355\376 boink:core.Asset.open!.media" > "$out" ;; *) printf "\317\372\355\376 plain" > "$out" ;; esac'
		echo 'echo "0 errors and 0 warnings found in 1 ms"'
	} > "$w/bin/fakeroc"
	chmod +x "$w/bin/fakeroc"
	for app in gpu media packs audio opus plain; do
		rm -rf "$w/app-$app"
		mkdir -p "$w/app-$app"
		printf 'app [main] { pf: platform "%s" }\n' "$url" > "$w/app-$app/$app.roc"
		if [ "$app" = opus ] || [ "$app" = media ]; then
			mkdir "$w/app-$app/assets"
			printf 'pack \216BkOpus\001' > "$w/app-$app/assets/sounds.pack"
		fi
		(cd "$w/app-$app" && env -u GPU_DIR -u MEDIA_DIR XDG_CACHE_HOME="$w/cache" "$BOINK" build --roc="$w/bin/fakeroc" "$app.roc") > "$w/app-$app.log" 2>&1 || { cat "$w/app-$app.log"; die "self-test: boink build of $app.roc failed"; }
		got=$(cd "$w/app-$app" && ls -d * licenses/* | grep -v '^licenses$' | LC_ALL=C sort | tr '\n' ' ')
		case $app in
		gpu) [ "$got" = "gpu gpu.roc libboink_gpu.dylib libwgpu_native.dylib licenses/boink.md licenses/wgpu-native.md " ] ;;
		media) [ "$got" = "assets libboink_media.dylib licenses/boink.md media media.roc " ] ;;
		packs) [ "$got" = "libboink_media.dylib libboink_packs.dylib licenses/boink-packs.md licenses/boink.md packs packs.roc " ] ;;
		audio) [ "$got" = "audio audio.roc libboink_audio.dylib libboink_media.dylib licenses/boink-audio.md licenses/boink.md " ] ;;
		opus) [ "$got" = "assets libboink_audio.dylib libboink_media.dylib libboink_opus.dylib licenses/boink-audio.md licenses/boink-opus.md licenses/boink.md opus opus.roc " ] ;;
		plain) [ "$got" = "licenses/boink.md plain plain.roc " ] ;;
		esac || { cat "$w/app-$app.log"; echo "release-macos: self-test FAIL: boink build of $app.roc left: $got"; rc=1; }
		echo "release-macos: self-test: boink build of $app.roc leaves: $got"
	done
	# GPUREL2: the list that `boink build` leaves has every license text.
	python3 -I scripts/wgpu_notices.py check "$w/app-gpu/licenses/wgpu-native.md" || { echo "release-macos: self-test FAIL: wgpu-native.md of boink build"; rc=1; }
	cmp -s "$pkg/gpu/libwgpu_native.dylib" "$w/app-gpu/libwgpu_native.dylib" || { echo "release-macos: self-test FAIL: not the bundle's libwgpu_native.dylib"; rc=1; }
	# A bundle without a library: boink build fails.
	rm "$pkg/gpu/libwgpu_native.dylib"
	if (cd "$w/app-gpu" && env -u GPU_DIR XDG_CACHE_HOME="$w/cache" "$BOINK" build --roc="$w/bin/fakeroc" gpu.roc) > "$w/app-gpu.log" 2>&1; then
		echo "release-macos: self-test FAIL: boink build passed with no libwgpu_native.dylib in the bundle"
		rc=1
	else
		echo "release-macos: self-test: no libwgpu_native.dylib in the bundle: $(grep 'GpuDevice' "$w/app-gpu.log")"
	fi
}

# boink_archive DIR [OUT]: the archived macOS boink (see the header). Without OUT, only the archive.
boink_archive() {
	local dir=$1 out=${2:-} f w x got want
	f=$(cd "$dir" && ls boink-*-aarch64-macos.tar.gz 2> /dev/null) || die "boink-archive: no boink-VERSION-aarch64-macos.tar.gz in $dir"
	[ "$(printf '%s\n' "$f" | wc -l)" -eq 1 ] || die "boink-archive: more than one archive in $dir: $f"
	[ -f "$dir/$f.sha256" ] || die "boink-archive: no $f.sha256"
	want=$(awk '{print $1; exit}' "$dir/$f.sha256")
	got=$(python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$dir/$f")
	[ "$(awk '{print $2; exit}' "$dir/$f.sha256" | sed 's/^\*//')" = "$f" ] || die "boink-archive: $f.sha256 names another file"
	[ "$got" = "$want" ] || die "boink-archive: $f has sha256 $got, $f.sha256 says $want"
	echo "release-macos: boink-archive: $f sha256 $got matches" >&2
	mkdir -p "$REL"
	w=$(mktemp -d "$REL/boink-archive.XXXXXX")
	x=$w/x
	mkdir -p "$x"
	tar -xzf "$dir/$f" -C "$x" || die "boink-archive: $f does not extract"
	want=$(printf '%s\n' LICENSE THIRD_PARTY_NOTICES.md bin bin/boink licenses licenses/boink licenses/boink/README.md \
		licenses/boink/llvm-LICENSE.TXT licenses/boink/musl-COPYRIGHT licenses/boink/zig-LICENSE | LC_ALL=C sort)
	got=$(tar -tzf "$dir/$f" | sed -e 's#^\./##' -e 's#/$##' | grep -v '^\.\{0,1\}$' | LC_ALL=C sort)
	[ "$got" = "$want" ] || { diff <(echo "$want") <(echo "$got") >&2 || true; die "boink-archive: $f holds other files than the release's"; }
	[ -x "$x/bin/boink" ] || die "boink-archive: bin/boink is not executable"
	python3 -I scripts/macho-adhoc-check.py "$x/bin/boink" || die "boink-archive: bin/boink is not an arm64 Mach-O executable whose ad-hoc signature covers it"
	if [ "$(uname -s)" = Darwin ]; then
		codesign -v --verbose=2 "$x/bin/boink" >&2 || die "boink-archive: codesign -v bin/boink failed"
		codesign -d --verbose=2 "$x/bin/boink" 2>&1 | grep -E '^(Identifier|Format|CodeDirectory|Signature)' >&2 || true
		# The mutant: the same binary with no signature must fail codesign -v and the Linux check.
		cp "$x/bin/boink" "$w/unsigned"
		codesign --remove-signature "$w/unsigned" || die "boink-archive: codesign --remove-signature failed"
		if codesign -v "$w/unsigned" 2> "$w/unsigned.err"; then die "boink-archive: mutant: codesign -v passes a boink with its signature removed"; fi
		echo "release-macos: boink-archive: mutant: unsigned copy fails codesign -v, as wanted: $(head -1 "$w/unsigned.err")" >&2
		if python3 -I scripts/macho-adhoc-check.py "$w/unsigned" 2> /dev/null; then die "boink-archive: mutant: macho-adhoc-check.py passes a boink with its signature removed"; fi
	else
		echo "release-macos: boink-archive: not a Mac: no codesign -v (macho-adhoc-check.py only)" >&2
	fi
	if [ -n "$out" ]; then
		BOINK=$x/bin/boink check "$out" counter
		# `boink dev` with no node on PATH, with the boink that users download (on the Mac only).
		[ "$(uname -s)" != Darwin ] || bash scripts/boink-dev-smoke.sh "$x/bin/boink" "$roc" "$w/dev" >&2 ||
			die "boink-archive: boink dev of the archived boink failed"
	fi
	rm -rf "$w"
	echo "release-macos: boink-archive: $f passed" >&2
}

# boink_archive_self_test: boink_archive on a small signed Mach-O and its mutants (see the header).
boink_archive_self_test() {
	local w=$REL/boink-archive-self-test zig=${ZIG:-$ROOT/tools/zig/zig} m fails=0 st
	rm -rf "$w"
	mkdir -p "$w/src" "$w/stage/bin" "$w/stage/licenses/boink"
	printf 'pub fn main() void {}\n' > "$w/src/main.zig"
	(cd "$w/src" && "$zig" build-exe -target aarch64-macos.15.0 -O ReleaseSmall -fstrip --cache-dir "$w/zc" --global-cache-dir "$w/zg" -femit-bin="$w/stage/bin/boink" main.zig) || die "self-test: zig did not link the Mach-O"
	for f in LICENSE THIRD_PARTY_NOTICES.md licenses/boink/README.md licenses/boink/llvm-LICENSE.TXT licenses/boink/musl-COPYRIGHT licenses/boink/zig-LICENSE; do
		echo "self-test $f" > "$w/stage/$f"
	done
	# pack CASE: the stage as DIR w/CASE with the archive and its sha256.
	pack() {
		mkdir -p "$w/$1"
		(cd "$st" && find . -mindepth 1 | sed 's#^\./##' | LC_ALL=C sort | tar --no-recursion -czf "$w/$1/boink-9.9.9-aarch64-macos.tar.gz" -T -)
		(cd "$w/$1" && python3 -I -c 'import hashlib, sys; f = sys.argv[1]; print(hashlib.sha256(open(f, "rb").read()).hexdigest() + "  " + f)' boink-9.9.9-aarch64-macos.tar.gz > boink-9.9.9-aarch64-macos.tar.gz.sha256)
	}
	# run CASE pass|MESSAGE
	run() {
		local log=$w/$1.log
		if (boink_archive "$w/$1") > "$log" 2>&1; then
			if [ "$2" = pass ]; then echo "release-macos: boink-archive self-test: $1: passes, as wanted"; else cat "$log"; echo "release-macos: boink-archive self-test FAIL: $1 passed"; fails=$((fails + 1)); fi
		elif [ "$2" != pass ] && grep -qF -- "$2" "$log"; then
			echo "release-macos: boink-archive self-test: $1: fails, as wanted: $(grep -F -- "$2" "$log" | head -1 | cut -c1-160)"
		else
			cat "$log"; echo "release-macos: boink-archive self-test FAIL: $1: wanted ${2}"; fails=$((fails + 1))
		fi
	}
	st=$w/stage; pack good; run good pass
	cp -R "$w/good" "$w/bad-sha256"
	python3 -I -c 'import sys; p = sys.argv[1]; s = open(p).read(); open(p, "w").write(("0" if s[0] != "0" else "1") + s[1:])' "$w/bad-sha256/boink-9.9.9-aarch64-macos.tar.gz.sha256"
	run bad-sha256 "says"
	for m in extra-file no-license changed-page no-signature x86-64 dylib; do
		rm -rf "$w/m"; cp -R "$w/stage" "$w/m"; st=$w/m
		case $m in
		extra-file) echo x > "$w/m/bin/extra" ;;
		no-license) rm "$w/m/LICENSE" ;;
		changed-page) python3 -I -c 'import sys; p = sys.argv[1]; d = bytearray(open(p, "rb").read()); d[100] ^= 0xFF; open(p, "wb").write(d)' "$w/m/bin/boink" ;;
		x86-64) python3 -I -c 'import struct, sys; p = sys.argv[1]; d = bytearray(open(p, "rb").read()); struct.pack_into("<I", d, 4, 0x01000007); open(p, "wb").write(d)' "$w/m/bin/boink" ;;
		dylib) python3 -I -c 'import struct, sys; p = sys.argv[1]; d = bytearray(open(p, "rb").read()); struct.pack_into("<I", d, 12, 6); open(p, "wb").write(d)' "$w/m/bin/boink" ;;
		no-signature) python3 -I - "$w/m/bin/boink" <<'PY'
import struct, sys
p = sys.argv[1]; d = bytearray(open(p, "rb").read()); off = 32
for _ in range(struct.unpack_from("<I", d, 16)[0]):
    cmd, size = struct.unpack_from("<II", d, off)
    if cmd == 0x1D:
        struct.pack_into("<I", d, off, 0x7FFF)  # an unknown command in its place
    off += size
open(p, "wb").write(d)
PY
			;;
		esac
		pack "$m"
		case $m in
		extra-file | no-license) run "$m" "holds other files" ;;
		changed-page) run "$m" "does not match its hash" ;;
		no-signature) run "$m" "no LC_CODE_SIGNATURE" ;;
		x86-64) run "$m" "not CPU_TYPE_ARM64" ;;
		dylib) run "$m" "not MH_EXECUTE" ;;
		esac
	done
	[ $fails = 0 ] || die "boink-archive self-test: $fails case(s) FAIL"
	rm -rf "$w"
	echo "release-macos: boink-archive self-test ok (the archive passes; a wrong sha256, an extra file, no LICENSE, a changed page, no signature, an x86_64 Mach-O, a dylib: each fails)"
}

# run_case NAME pass|fail [VAR=VALUE...]: `bundle` on the self-test's fake host; sets rc=1 when
# the result is not the wanted one.
run_case() {
	local name=$1 want=$2 got w=$REL/self-test/x-u-y fx=$ROOT/tests/macos/stub-probe
	shift 2
	if env ${@+"$@"} PATH="$w/bin:$PATH" LIB="$w/libhost.a" MACOS_SDK="$fx/sdk" SKIP_HOST_CHECK=1 BASE_URL=https://example.invalid/9.9.9 \
		bash "$ROOT/scripts/release-macos.sh" bundle 9.9.9 "$w/out-$name" > "$w/$name.log" 2>&1; then got=pass; else got=fail; fi
	if [ "$got" = "$want" ]; then
		echo "release-macos: self-test: $name: $got, as wanted: $(grep 'release-macos: ' "$w/$name.log" | tail -1 | cut -c1-160)"
	else
		cat "$w/$name.log"
		echo "release-macos: self-test FAIL: $name: $got, wanted $want"
		rc=1
	fi
}

# mutant NAME MESSAGE: check_stage of the changed copy self-test/m fails with MESSAGE; else rc=1.
mutant() {
	local got w=$REL/self-test/x-u-y
	if got=$( (check_stage "$w/m" "$core_url") 2>&1); then
		echo "release-macos: self-test FAIL: $1: the stage check passed"
		rc=1
	elif ! grep -qF -- "$2" <<< "$got"; then
		printf '%s\n' "$got"
		echo "release-macos: self-test FAIL: $1: not the message: $2"
		rc=1
	else
		echo "release-macos: self-test: $1: fails, as wanted: $(tail -1 <<< "$got")"
	fi
}

cmd=${1:-}
shift || true
case $cmd in
bundle)
	[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: scripts/release-macos.sh bundle VERSION [OUT_DIR]"
	macos_release "$1" "${2:-dist/macos-$1}"
	;;
check) check "$@" ;;
host-control) host_control ;;
host-check) host_check ;;
licenses)
	[ $# -eq 1 ] && [ -d "$1" ] || die "usage: scripts/release-macos.sh licenses DIR"
	platform_licenses "$1"
	;;
self-test) self_test ;;
boink-archive)
	[ $# -ge 1 ] && [ $# -le 2 ] && [ -d "$1" ] || die "usage: scripts/release-macos.sh boink-archive DIR [OUT_DIR]"
	boink_archive "$@"
	;;
boink-archive-self-test) boink_archive_self_test ;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
