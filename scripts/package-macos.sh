#!/usr/bin/env bash
# The macOS platform's release SDK.
#
# The SDK carries a prebuilt host, so an app author needs `roc` and the Command Line Tools
# only: no Xcode, no Zig, no checkout. It is a directory, not a URL platform: the link stubs
# are made on the user's Mac by bin/boink-macos-stubs into the SDK's own targets/, and Apple's
# stubs are never in the archive.
#
#   scripts/package-macos.sh sdk [--dry-run] [VERSION] [OUT_DIR]
#       OUT_DIR (default dist/macos-VERSION) gets:
#         roc-boink-macos-VERSION-arm64-macos.tar.gz   the SDK, laid out as the repository
#                                 (so boink finds the macOS schema by the platform's path):
#           platforms/macos/      main.roc (core named by its release URL, the Linux test
#                                 target x64glibc removed), Host.roc, Worker.roc, LICENSE-UPL,
#                                 THIRD_PARTY_LICENSES.md, UPSTREAM.md, and
#                                 targets/arm64mac/libhost.a (the release build; no stubs)
#           bin/boink             the template compiler, built here for aarch64-macos.15.0 and
#                                 the baseline CPU (any Apple silicon Mac with macOS 15), not
#                                 for the build machine; minos over 15.0 fails the packing
#           bin/boink-macos-stubs   the link stubs from the Mac's SDK (platforms/macos/sdk/)
#           bin/boink-macos-bundle  NAME.app of a built app, ad-hoc signed (platforms/macos/sdk/)
#           libexec/macos-sysroot.py  the sysroot helper of boink-macos-stubs
#           examples/counter_tpl/ app.roc (core and roc-boink-appkit by their release URLs)
#                                 and Counter.boink
#           LICENSE, THIRD_PARTY_NOTICES.md, licenses/ (licenses/boink/: the texts for the
#                                 Zig code in bin/boink and libhost.a, as the table of
#                                 zig/boink/licenses/README.md), README.md
#         roc-boink-core-HASH.tar.zst, roc-boink-appkit-HASH.tar.zst   the two bundles the
#                                 SDK names, made here as scripts/release.sh makes them
#         manifest-macos.json     version, commit, run, roc, base_url, and for the two bundles
#                                 and the archive: name, file, url, sha256, bytes (and the
#                                 bundles' hash). scripts/release-check-macos.sh compares it
#                                 with release.sh's manifest.json.
#       The SDK holds no copy of core or of a package that depends on it (one-core rule): a
#       .roc other than the platform's three and the example's app.roc, a .tbd, a
#       macos-sysroot, or a header that does not name core by its release URL fails the
#       packing. A host that is not the release build, or has a symbol of the test build,
#       fails it too (`host-check`).
#       --dry-run (any OS): no host, no archive; boink cross-built, the bundles, the staged tree and its checks,
#       then the staged files are listed. Runs on Linux.
#       BASE_URL overrides the release URL base (release.sh's default for VERSION).
#   scripts/package-macos.sh licenses DIR
#       write the license files of the SDK into DIR, as `sdk` does (a missing text fails it).
#   scripts/package-macos.sh host-control
#       the positive control of host-check, on a test build (scripts/macos.sh host test): each
#       pattern of scripts/macos-test-symbols.txt matches there on its own. Then it removes
#       targets/arm64mac and the engine library, so the release host is built fresh. macOS only.
#   scripts/package-macos.sh host-check
#       the test code rule on platforms/macos/targets/arm64mac/libhost.a: targets/arm64mac/
#       variant is `release` and `nm` finds no symbol of host/test/*.swift and no engine test
#       entry (test hooks add 0 B to a release build); and no object of it has a minos over
#       15.0 (scripts/macos-minos.py); and the Command Line Tools' SDK, 15.5 or older, exports
#       each undefined _swift_ symbol (scripts/macos-undefined.py): a host built with a newer
#       Swift than the user's SDK does not link. macOS only.
#   scripts/package-macos.sh user-tools clt16|xcode26
#       print the selected developer directory, SDK and swiftc, and fail unless they are the
#       Command Line Tools with SDK 15.5 or older (clt16), or an Xcode's SDK 26.x (xcode26).
#   scripts/package-macos.sh user-build clt16|xcode26 OUT_DIR DIR
#       user-tools, then a user's build of counter_tpl in DIR (absolute) from OUT_DIR's archive:
#       stubs, boink build, launch, bundle, codesign --verify. macOS only.
#   scripts/package-macos.sh prime HOME OUT_DIR
#       put the bundles of OUT_DIR/manifest-macos.json into the Roc cache of HOME
#       (HOME/.cache/roc/packages) from a server on 127.0.0.1, as a download of their
#       release URLs would (the CI smoke test: the URLs are not uploaded yet).
#
# Needs: tools/roc/roc (ROC), python3, tar; for `sdk` without --dry-run a Mac with
# scripts/macos.sh host (release) run first, and tools/zig/zig (ZIG) for boink. Bash 3.2 is enough (no GNU find or sha256sum).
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
ZIG=${ZIG:-$ROOT/tools/zig/zig}
# The minimum macOS of everything shipped (as scripts/macos.sh SWIFT_TARGET and build.zig `mac`).
MIN_MACOS=15.0
# The oldest Command Line Tools the SDK is linked with: 16.4 (Swift 6.1.2, SDK 15.5).
PROMISED_SDK=15.5
CLT=${CLT:-/Library/Developer/CommandLineTools}
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh

die() { echo "package-macos: $*" >&2; exit 1; }

# user_tools SET: the selected tools are those of a stub set the release check links with.
#   clt16    the Command Line Tools with SDK 15.5 or older: a newer one would hide a symbol
#            that the user's SDK lacks
#   xcode26  the SDK 26.x of an Xcode, not of the Command Line Tools
user_tools() {
	local path version pkg
	[ -z "${DEVELOPER_DIR:-}${SDKROOT:-}${TOOLCHAINS:-}" ] || die "user-tools: DEVELOPER_DIR, SDKROOT or TOOLCHAINS is set, and wins over xcode-select"
	path=$(xcrun --sdk macosx --show-sdk-path) || die "user-tools: no SDK"
	version=$(xcrun --sdk macosx --show-sdk-version) || die "user-tools: no SDK version"
	echo "package-macos: user-tools $1: developer dir $(xcode-select -p), SDK $version at $path" >&2
	swiftc --version >&2 || die "user-tools: no swiftc"
	[[ $version =~ ^[0-9]+(\.[0-9]+)*$ ]] || die "user-tools: the SDK version '$version' is not a version"
	case $1 in
	clt16)
		case $path in "$CLT"/*) ;; *) die "user-tools: the SDK is not the Command Line Tools' ($CLT)" ;; esac
		python3 -I -c 'import sys; a, b = ([int(p) for p in (v.split(".") + ["0"])[:2]] for v in sys.argv[1:]); sys.exit(a > b)' "$version" "$PROMISED_SDK" \
			|| die "user-tools: the SDK $version is newer than the promised $PROMISED_SDK"
		;;
	xcode26)
		[ "${version%%.*}" = 26 ] || die "user-tools: the SDK $version is not 26.x"
		case $path in /Applications/Xcode*.app/*) ;; *) die "user-tools: the SDK is not an Xcode's" ;; esac
		echo "package-macos: user-tools: this is the Xcode SDK $version, NOT the Command Line Tools'" >&2
		;;
	clt26)
		case $path in "$CLT"/*) ;; *) die "user-tools: the SDK is not the Command Line Tools' ($CLT): $path" ;; esac
		[ "$(xcode-select -p)" = "$CLT" ] || die "user-tools: the developer dir is not $CLT: $(xcode-select -p)"
		pkg=$(pkgutil --pkg-info=com.apple.pkg.CLTools_Executables) || die "user-tools: no package com.apple.pkg.CLTools_Executables: the Command Line Tools are not installed"
		printf '%s\n' "$pkg" | sed 's/^/package-macos: user-tools clt26: pkgutil: /' >&2
		case $pkg in *"version: 26."*) ;; *) die "user-tools: the Command Line Tools are not 26.x" ;; esac
		[ "${version%%.*}" = 26 ] || die "user-tools: the SDK $version is not 26.x"
		;;
	*) die "user-tools: no set $1 (clt16, clt26, xcode26)" ;;
	esac
}

# user_build SET OUT_DIR DIR: what a user does, in DIR, with the archive of OUT_DIR alone and the
# selected tools: unpack, then the commands of its README.md, line by line as they are written
# there (readme_lines); after them the launch, codesign --verify and the opened app are checked.
# The commands of the sections of the SDK's README that a user runs: their indented lines.
readme_lines() { # README
	awk '/^## / { on = ($0 == "## Once: the link stubs" || $0 == "## Build, bundle, run") } on && sub(/^    /, "")' "$1"
}

user_build() {
	[ $# -eq 3 ] || die "usage: scripts/package-macos.sh user-build clt16|clt26|xcode26 OUT_DIR DIR"
	local set=$1 out=$2 dir=$3 want file got top code=0 line lines=() ran= pid i
	user_tools "$set"
	read -r want file <<< "$(python3 -I -c 'import json, sys; print(*[(f["sha256"], f["file"]) for f in json.load(open(sys.argv[1]))["files"] if f["name"] == "roc-boink-macos"][0])' "$out/manifest-macos.json")"
	got=$(python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$out/$file")
	[ -n "$want" ] && [ "$got" = "$want" ] || die "user-build: $file is not the archive of manifest-macos.json"
	echo "package-macos: user-build $set: $file $got" >&2
	rm -rf "${dir:?}"
	mkdir -p "$dir/home"
	prime "$dir/home" "$out"
	tar -C "$dir" -xzf "$out/$file"
	top=$dir/${file%-arm64-macos.tar.gz}
	cd "$top"
	got=$(find . -name '*.tbd') || die "user-build: find failed"
	[ -z "$got" ] || die "user-build: the archive has stubs"
	export XDG_CACHE_HOME=$dir/home/.cache ROC=$roc
	while IFS= read -r line; do lines+=("$line"); done < <(readme_lines README.md)
	for line in ${lines[@]+"${lines[@]}"}; do
		echo "package-macos: user-build $set: README: $line" >&2
		# At most 300 s a line (macOS has no timeout(1)): perl's alarm ends it.
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 300 bash -c "$line" < /dev/null || die "user-build $set: the README's line failed: $line"
		case $line in
		bin/boink-macos-stubs*) ran+=stubs. ;;
		"bin/boink build "*) ran+=build.; user_launch "$set" ;;
		bin/boink-macos-bundle*)
			ran+=bundle.
			codesign --verify --strict build/Counter.app || die "user-build $set: the signature does not hold"
			;;
		"open "*)
			ran+=open.
			pid=
			for ((i = 0; i < 40; i++)); do pid=$(pgrep -x Counter) && break; sleep 0.5; done
			[ -n "$pid" ] || die "user-build $set: no process Counter 20 s after: $line"
			kill $pid || die "user-build $set: Counter ended by itself after: $line"
			;;
		esac
	done
	[ "$ran" = stubs.build.bundle.open. ] || die "user-build $set: the README's commands are not stubs, build, bundle, open: $ran"
	echo "package-macos: user-build $set: linked, launched, bundled, verified, opened" >&2
}

# The program of user_build: at most 60 s, its first turn's timing line, exit 0.
user_launch() { # set
	local set=$1 code=0
	[ -x build/Counter ] || die "user-build $set: boink build made no program"
	BOINK_TIMING=1 perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 60 build/Counter > timing.out 2> timing.err || code=$?
	sed -n '1,40s/^/  /p' timing.err
	[ $code = 0 ] || die "user-build $set: the launch exits $code"
	grep -q '^boink-timing:' timing.err || die "user-build $set: the launch has no boink-timing line"
}

host_control() {
	local lib=$TARGET/libhost.a variant
	variant=$(cat "$TARGET/variant" 2> /dev/null || echo none)
	[ "$variant" = test ] || die "$lib is the $variant build, not test (scripts/macos.sh host test)"
	scripts/macos-test-symbols.sh control "$lib" || die "a pattern of the test code check is stale, or $lib could not be checked"
	# The test build must not be there when the release host is built, nor its engine library.
	rm -rf "$TARGET" zig-out/lib/libboink_engine.a
	echo "package-macos: host-control: every pattern matches the test build, which is now removed" >&2
}

host_check() {
	local lib=$TARGET/libhost.a variant
	[ -f "$lib" ] || die "no $lib (scripts/macos.sh host)"
	variant=$(cat "$TARGET/variant" 2> /dev/null || echo none)
	[ "$variant" = release ] || die "$lib is the $variant build, not release (scripts/macos.sh host)"
	scripts/macos-test-symbols.sh release "$lib" || die "$lib has test code, or its symbols could not be checked"
	python3 -I scripts/macos-minos.py "$MIN_MACOS" "$lib" >&2 || die "$lib has an object for a newer macOS than $MIN_MACOS"
	mkdir -p "$REL"
	"${NM:-nm}" "$lib" > "$REL/nm.txt" 2> "$REL/nm.err" || { head -5 "$REL/nm.err" >&2; die "nm $lib failed"; }
	# libSystem and the libraries of main.roc's arm64mac inputs.
	python3 -I scripts/macos-undefined.py "$PROMISED_SDK" "$CLT/SDKs/MacOSX.sdk" "$REL/nm.txt" \
		usr/lib/libSystem.tbd usr/lib/libobjc.tbd usr/lib/swift/libswiftCore.tbd usr/lib/swift/libswiftDispatch.tbd usr/lib/swift/libswiftObjectiveC.tbd \
		System/Library/Frameworks/Foundation.framework/Foundation.tbd >&2 \
		|| die "$lib does not link with the Command Line Tools' SDK $PROMISED_SDK (build the host with Xcode 16.4)"
	echo "package-macos: host-check: $lib is the release build with 0 symbols of the test build" >&2
}

# boink_dist OUT: boink for any Apple silicon Mac with macOS MIN_MACOS, on any build machine.
# `zig build boink` targets the build machine (its CPU features and its macOS version). The
# frontend schemas are modules (build.zig addSchemas, package-blitz.sh boink_dist).
boink_dist() {
	"$ZIG" build-exe -OReleaseSafe -fstrip -target "aarch64-macos.$MIN_MACOS" -mcpu=baseline \
		--dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink -Mroot=zig/boink/src/main.zig \
		-Mcore_boink=packages/core/boink.zon -Mhtml_boink=packages/html/boink.zon \
		-Mdvui_boink=packages/dvui/boink.zon -Mmacos_boink=packages/macos/boink.zon \
		-femit-bin="$1" --cache-dir "$REL/boink-cache" >&2 || die "boink did not build"
	python3 -I scripts/macos-minos.py "$MIN_MACOS" "$1" >&2 || die "bin/boink does not run on every Mac with macOS $MIN_MACOS"
}

# roc_nightly: the nightly that roc names.
roc_nightly() {
	local v
	v=$("$roc" version) || die "$roc version failed"
	[[ $v =~ nightly-[0-9a-z-]+ ]] || die "$roc version names no nightly: $v"
	printf '%s\n' "${BASH_REMATCH[0]}"
}

# replace FILE OLD NEW: replace the text; fail when it is not there (as release.sh).
replace() {
	python3 -I - "$1" "$2" "$3" << 'PY'
import sys
path, old, new = sys.argv[1:]
s = open(path).read()
if old not in s:
    sys.exit(f"{path}: text not found: {old!r}")
open(path, "w").write(s.replace(old, new))
PY
}

# notices DIR: LICENSE, THIRD_PARTY_NOTICES.md and licenses/ (as release.sh).
notices() {
	cp LICENSE THIRD_PARTY_NOTICES.md "$1/"
	cp -R licenses "$1/"
}

# boink_texts: the files of a boink archive, `SOURCE ARCHIVE_PATH` a line.
boink_texts() { sed -n 's/^| `\([^`]*\)` | `\([^`]*\)` |.*/\1 \2/p' zig/boink/licenses/README.md; }

# sdk_licenses DIR: the license files of the SDK into DIR. A missing text fails.
sdk_licenses() {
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

# check_licenses DIR: the SDK in DIR has each text of the table, unchanged.
check_licenses() {
	local src dest texts
	texts=$(boink_texts) || die "cannot read zig/boink/licenses/README.md"
	[ -n "$texts" ] || die "zig/boink/licenses/README.md lists no file"
	while read -r src dest; do
		cmp -s "$src" "$1/$dest" || die "the SDK has no $dest, or another text than $src"
	done <<< "$texts"
	for dest in licenses/boink/zig-LICENSE licenses/boink/musl-COPYRIGHT licenses/boink/llvm-LICENSE.TXT licenses/joy/LICENSE licenses/joy/README.md; do
		[ -s "$1/$dest" ] || die "the SDK has no $dest"
	done
}

# bundle WORK NAME OUT: bundle WORK/NAME as release.sh's bundle() does (main.roc first, then
# every other file in C order, compression 19) into OUT/NAME-HASH.tar.zst; print that name.
bundle() {
	local dir=$1/$2 tmp=$1/bundle log files=() f got list
	rm -rf "$tmp"
	mkdir -p "$tmp"
	list=$(cd "$dir" && find . -type f ! -path ./main.roc | sed 's#^\./##' | LC_ALL=C sort) && [ -n "$list" ] || die "no file list of $2"
	while IFS= read -r f; do files+=("$f"); done <<< "$list"
	log=$(cd "$dir" && roc_in "$1/home" bundle --output-dir "$tmp" --compression 19 main.roc "${files[@]}" 2>&1) || true
	got=$(cd "$tmp" && ls ./*.tar.zst 2> /dev/null || true)
	if [ "$(printf '%s' "$got" | grep -c .)" -ne 1 ]; then
		printf '%s\n' "$log" >&2
		die "the bundle of $2 failed"
	fi
	got=${got#./}
	mv "$tmp/$got" "$3/$2-$got"
	printf '%s\n' "$2-$got"
}

# The core and appkit bundles, as release.sh makes them. Sets core_file, appkit_file.
bundles() { # work out base
	local work=$1 out=$2 base=$3
	new_home "$work/home"
	mkdir "$work/serve"
	serve_dir "$work/serve" "$work"
	mkdir "$work/roc-boink-core"
	cp packages/core/*.roc "$work/roc-boink-core/"
	notices "$work/roc-boink-core"
	core_file=$(bundle "$work" roc-boink-core "$out")
	cp "$out/$core_file" "$work/serve/"
	fetch "$work/home" "$work" "$core_file" package || die "cannot fetch $core_file"
	mkdir "$work/roc-boink-appkit"
	cp packages/macos/*.roc "$work/roc-boink-appkit/"
	notices "$work/roc-boink-appkit"
	replace "$work/roc-boink-appkit/main.roc" 'core: "../core/main.roc"' "core: \"$base/$core_file\""
	appkit_file=$(bundle "$work" roc-boink-appkit "$out")
}

readme() { # version core_url appkit_url
	local nightly
	nightly=$(grep -o 'nightly-[0-9a-z-]*' $PF/main.roc) || die "$PF/main.roc names no nightly"
	nightly=${nightly%%$'\n'*}
	cat << EOF
# Boink for macOS $1 (Apple silicon, macOS 15 or newer)

Native AppKit apps from \`.boink\` templates with the macOS controls (\`roc-boink-appkit\`).
The host is prebuilt (\`platforms/macos/targets/arm64mac/libhost.a\`, the Swift host with
the Zig engine adapter). You need:

- an Apple silicon Mac with macOS 15 or newer;
- the Command Line Tools (\`xcode-select --install\`); Xcode is not needed. The host is built with
  Swift 6.1.2 (Xcode 16.4). The release check links, launches and bundles an app with the
  stubs of the Command Line Tools 16.4 (SDK $PROMISED_SDK, the oldest checked) and of the
  SDK 26.2 of Xcode 26.3 (not of the Command Line Tools 26);
- \`roc\` $nightly on PATH.

## Once: the link stubs

    bin/boink-macos-stubs

It copies the \`.tbd\` stubs of the libraries the platform links (libobjc, the Swift runtime,
AppKit, Foundation and others) from your Mac's own SDK into \`platforms/macos/targets/\`. The
stubs are Apple's files, so the SDK does not ship them. Run it again after the Command
Line Tools change.

## Build, bundle, run

<!-- mkdir: bx1: boink creates it; remove this line -->

    mkdir -p build
    bin/boink build --output=build/Counter examples/counter_tpl/app.roc
    bin/boink-macos-bundle --exe build/Counter --app examples/counter_tpl --id com.example.counter --version 1.0.0
    open build/Counter.app

\`bin/boink build\` compiles the templates and runs \`roc build\`, which links the app with
roc's own linker and signs it ad-hoc: no \`ld\`, \`swiftc\` or \`xcrun\`. It uses the \`roc\` on
PATH (or \`ROC=path\`). The first build downloads the packages the header names; after that
Roc's cache serves them.

\`bin/boink-macos-bundle --exe EXE --id ID --version X.Y.Z [--app DIR] [--name NAME]
[--icon PNG] [--build N] [--out DIR]\` writes NAME.app: the program, \`Info.plist\`, the icon
(from a 1024 px PNG) and the app's \`assets/\` in \`Contents/Resources/assets/\`. It signs the
bundle ad-hoc and checks the signature.

## An app's header

    app [Model, init!, ops, view] {
        core: "$2",
        macos: "$3",
        pf: platform "<path to this SDK>/platforms/macos/main.roc",
    }

The platform is named by its path in this SDK; \`core\` and \`macos\` by their release URLs.
Name core by exactly this URL: the platform names it so, and two spellings of core are two
packages.

## Gatekeeper

Apps are signed ad-hoc, not with a Developer ID, and not notarized. An app you build on
your own Mac runs. A copy sent to another Mac through a browser, mail or AirDrop is
quarantined and blocked: on that Mac run \`xattr -dr com.apple.quarantine NAME.app\`, or use
System Settings, Privacy & Security, Open Anyway. The same holds for this SDK when a browser
downloads it: download it with \`curl\`, or run \`xattr -dr com.apple.quarantine\` on the
unpacked directory.

## Licenses

\`LICENSE\` (UPL 1.0), \`THIRD_PARTY_NOTICES.md\` and \`licenses/\` (\`licenses/boink/\` for the
Zig code in \`bin/boink\` and \`libhost.a\`); for the platform,
\`platforms/macos/LICENSE-UPL\` and \`platforms/macos/THIRD_PARTY_LICENSES.md\`.
EOF
}

# check_stage DIR CORE_URL APPKIT_URL: the one-core rule and no stray file.
check_stage() {
	local top=$1 core_url=$2 appkit_url=$3 want got f
	want=$(printf '%s\n' examples/counter_tpl/app.roc $PF/Host.roc $PF/Worker.roc $PF/main.roc | LC_ALL=C sort)
	got=$(cd "$top" && find . -name '*.roc' | sed 's#^\./##' | LC_ALL=C sort)
	if [ "$got" != "$want" ]; then
		echo "package-macos: the stage has .roc files other than the platform's and the example's:" >&2
		diff <(echo "$want") <(echo "$got") >&2 || true
		return 1
	fi
	got=$(cd "$top" && find . -name '*.tbd' -o -name macos-sysroot)
	[ -z "$got" ] || { printf '  %s\n' $got >&2; die "the stage has Apple's stubs (the user's Mac makes them: bin/boink-macos-stubs)"; }
	for f in "$top/$PF/main.roc" "$top/examples/counter_tpl/app.roc"; do
		grep -qF "core: \"$core_url\"," "$f" || die "$f does not name core by $core_url"
		! grep -nE '^[^#]*(core|macos): "\.{1,2}/' "$f" >&2 || die "$f names a package by a path (a second core)"
	done
	grep -qF "macos: \"$appkit_url\"," "$top/examples/counter_tpl/app.roc" || die "the example does not name roc-boink-appkit by $appkit_url"
	! grep -n 'x64glibc' "$top/$PF/main.roc" >&2 || die "the platform keeps the Linux test target"
	check_licenses "$top"
}

sdk() {
	local dry=0
	if [ "${1:-}" = --dry-run ]; then
		dry=1
		shift
	fi
	local version=${1:-0.0.1}
	local out=${2:-dist/macos-$version}
	[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
	local base=${BASE_URL:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
	base=${base%/}
	local name="roc-boink-macos-$version-arm64-macos"
	[ $dry = 1 ] || host_check
	python3 -I scripts/licenses-check.py || die "the license files do not agree with the tree"

	mkdir -p "$out" "$REL"
	out=$(cd "$out" && pwd)
	rm -f "$out"/roc-boink-core-*.tar.zst "$out"/roc-boink-appkit-*.tar.zst "$out/$name.tar.gz" "$out/manifest-macos.json"
	local work
	work=$(mktemp -d "$REL/work.XXXXXX")
	serve_pid=
	# shellcheck disable=SC2064
	# The server ends without the shell's "Terminated" notice: `wait` reaps it with stderr
	# closed. A server that fails before that is reported with its log (serve_dir, fetch).
	trap "[ -z \"\$serve_pid\" ] || { kill \"\$serve_pid\" && wait \"\$serve_pid\"; } 2> /dev/null || true; rm -rf '$work'" EXIT
	bundles "$work" "$out" "$base"
	local core_url=$base/$core_file appkit_url=$base/$appkit_file

	# The archive's top directory has no machine in its name: an app's header holds the path.
	local dirname=roc-boink-macos-$version
	local top=$REL/$dirname
	rm -rf "$top"
	mkdir -p "$top/$PF" "$top/bin" "$top/libexec" "$top/examples/counter_tpl"
	cp $PF/main.roc $PF/Host.roc $PF/Worker.roc $PF/LICENSE-UPL $PF/THIRD_PARTY_LICENSES.md $PF/UPSTREAM.md "$top/$PF/"
	replace "$top/$PF/main.roc" 'core: "../../packages/core/main.roc",' "core: \"$core_url\","
	# The Linux test target (an archive linked with engine/linux_host.zig) is the repository's.
	replace "$top/$PF/main.roc" '		# The Linux test target (decision O1, step M0): the app alone as an archive. `zig
		# build macos-linux-test` links it with the Linux test host (`engine/linux_host.zig`:
		# the same engine adapter with a recording sink instead of the Swift host).
		x64glibc: {
			inputs: [app],
			output: Archive,
		},
' ''
	if [ $dry = 0 ]; then
		mkdir -p "$top/$TARGET"
		cp "$TARGET/libhost.a" "$top/$TARGET/libhost.a"
	fi
	boink_dist "$top/bin/boink"
	cp $PF/sdk/boink-macos-stubs $PF/sdk/boink-macos-bundle "$top/bin/"
	chmod 755 "$top/bin/"*
	cp scripts/macos-sysroot.py "$top/libexec/"
	cp examples/macos/counter_tpl/app.roc examples/macos/counter_tpl/Counter.boink "$top/examples/counter_tpl/"
	replace "$top/examples/counter_tpl/app.roc" 'core: "../../../packages/core/main.roc",' "core: \"$core_url\","
	replace "$top/examples/counter_tpl/app.roc" 'macos: "../../../packages/macos/main.roc",' "macos: \"$appkit_url\","
	replace "$top/examples/counter_tpl/app.roc" 'pf: platform "../../../platforms/macos/main.roc",' 'pf: platform "../../platforms/macos/main.roc",'
	sdk_licenses "$top"
	readme "$version" "$core_url" "$appkit_url" > "$top/README.md"
	check_stage "$top" "$core_url" "$appkit_url"

	local archive=
	if [ $dry = 0 ]; then
		archive=$out/$name.tar.gz
		# COPYFILE_DISABLE: no ._ files of macOS extended attributes.
		COPYFILE_DISABLE=1 tar -C "$REL" -czf "$archive" "$dirname"
	fi
	local commit tracked= sources= nightly
	nightly=$(roc_nightly)
	commit=$(git rev-parse HEAD 2> /dev/null) || commit=unknown
	# Untracked files count only where the bundles and the SDK come from: the runner has logs and
	# a Zig cache in the checkout, which are not sources.
	if [ "$commit" != unknown ]; then
		tracked=$(git status --porcelain --untracked-files=no) || die "git status failed"
		sources=$(git status --porcelain -- packages platforms hostlib zig examples licenses scripts) || die "git status failed"
		[ -z "$tracked$sources" ] || commit+=-dirty
	fi
	python3 -I - "$out" "$version" "$commit" "${GITHUB_RUN_ID:-}" "$nightly" "$base" "$core_file" "$appkit_file" "${archive##*/}" << 'PY'
import hashlib, json, os, sys
out, version, commit, run, roc, base, core, appkit, archive = sys.argv[1:]
files = []
def add(name, file, **more):
    data = open(os.path.join(out, file), "rb").read()
    files.append({"name": name, **more, "file": file, "url": base + "/" + file, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
for name, file in (("roc-boink-core", core), ("roc-boink-appkit", appkit)):
    add(name, file, hash=file[len(name) + 1:-len(".tar.zst")])
if archive:
    add("roc-boink-macos", archive)
with open(os.path.join(out, "manifest-macos.json"), "w") as f:
    json.dump({"version": version, "commit": commit, "run": run, "roc": roc, "base_url": base, "files": files}, f, indent=2)
    f.write("\n")
PY
	if [ $dry = 1 ]; then
		echo "package-macos: dry run, the staged tree $top (no libhost.a, no archive):" >&2
		(cd "$top" && find . -type f | sed 's#^\./##' | LC_ALL=C sort | while IFS= read -r f; do printf '%9s  %s\n' "$(wc -c < "$f" | tr -d ' ')" "$f"; done)
	else
		echo "package-macos: $archive ($(du -h "$archive" | cut -f1)); libhost.a $(du -h "$top/$TARGET/libhost.a" | cut -f1)" >&2
	fi
	echo "package-macos: $out/manifest-macos.json: core $core_file, appkit $appkit_file" >&2
}

prime() { # home out
	[ $# -eq 2 ] || die "usage: scripts/package-macos.sh prime HOME OUT_DIR"
	local home=$1 out=$2 work f list
	[ -f "$out/manifest-macos.json" ] || die "no $out/manifest-macos.json (scripts/package-macos.sh sdk)"
	mkdir -p "$home" "$REL"
	work=$(mktemp -d "$REL/prime.XXXXXX")
	serve_pid=
	# shellcheck disable=SC2064
	# The server ends without the shell's "Terminated" notice: `wait` reaps it with stderr
	# closed. A server that fails before that is reported with its log (serve_dir, fetch).
	trap "[ -z \"\$serve_pid\" ] || { kill \"\$serve_pid\" && wait \"\$serve_pid\"; } 2> /dev/null || true; rm -rf '$work'" EXIT
	serve_dir "$(cd "$out" && pwd)" "$work"
	list=$(python3 -I -c 'import json, sys; print(" ".join(f["file"] for f in json.load(open(sys.argv[1]))["files"] if f["file"].endswith(".tar.zst")))' "$out/manifest-macos.json") && [ -n "$list" ] || die "$out/manifest-macos.json names no bundle"
	for f in $list; do
		fetch "$home" "$work" "$f" package || die "cannot fetch $f"
		echo "package-macos: $f in $home/.cache/roc/packages" >&2
	done
}

cmd=${1:-}
shift || true
case $cmd in
sdk) sdk "$@" ;;
user-tools) user_tools "${1:-}" ;;
user-build) user_build "$@" ;;
host-control) host_control ;;
licenses)
	[ $# -eq 1 ] && [ -d "$1" ] || die "usage: scripts/package-macos.sh licenses DIR"
	sdk_licenses "$1"
	;;
host-check) host_check ;;
prime) prime "$@" ;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
