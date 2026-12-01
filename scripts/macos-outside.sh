#!/usr/bin/env bash
# An outside user's build of a macOS app (platforms/macos/README.md, "Runner checks"): only what a
# user would get is copied to a directory outside the checkout, and the app is built there with the
# Command Line Tools (no Xcode). The release has no macOS part today (scripts/release.sh is web
# only), so `stage` copies the closest stand-in from the checkout. When a macOS release exists,
# replace `stage` by the unpacking of its archive into STAGE_DIR and keep the rest: `stubs`,
# `build` and `launch` read only STAGE_DIR.
#
#   scripts/macos-outside.sh stage DIR        copy the stand-in of a release into DIR (outside the checkout)
#   scripts/macos-outside.sh stubs DIR        the .tbd stubs and the sysroot in DIR, made from the SDK of
#                                             `xcrun` (select the Command Line Tools first), as a user would
#   scripts/macos-outside.sh bundled DIR      the stubs and the sysroot from the checkout's host build (the
#                                             Xcode SDK) instead: what a release could ship, so no Apple tool
#                                             is needed to build (measured only, never shipped)
#   scripts/macos-outside.sh build DIR APP [bare]   build APP in DIR; `bare`: with no Apple tools (a clean
#                                             environment, DEVELOPER_DIR pointing nowhere)
#   scripts/macos-outside.sh launch DIR APP   run the built app with BOINK_TIMING=1 (it quits after turn 1)
#   scripts/macos-outside.sh gaps             what a release lacks today, checked against the checkout
#
# Needs in the checkout: scripts/macos.sh host (the release build) and zig build boink. Results go to
# .tmp/outside/summary.md of the checkout (the job summary).
set -u
export LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SUMMARY=$ROOT/.tmp/outside/summary.md
mkdir -p "$ROOT/.tmp/outside"
note() { printf '%s\n' "$*" | tee -a "$SUMMARY"; }

stage() { # dir
	local dir=$1 app
	case $dir in "$ROOT"|"$ROOT"/*) echo "outside: $dir is inside the checkout" >&2; return 2 ;; esac
	rm -rf "${dir:?}"
	mkdir -p "$dir/platforms/macos/targets/arm64mac" "$dir/examples/macos" "$dir/bin" "$dir/tools" "$dir/scripts" "$dir/out"
	# The platform: its sources and the release host, never the stubs or the sysroot (a user's SDK makes those).
	rsync -a --exclude targets "$ROOT/platforms/macos/" "$dir/platforms/macos/"
	cp "$ROOT/platforms/macos/targets/arm64mac/libhost.a" "$ROOT/platforms/macos/targets/arm64mac/variant" "$dir/platforms/macos/targets/arm64mac/"
	rsync -a "$ROOT/packages/" "$dir/packages/"
	for app in counter_tpl stopwatch_tpl; do
		rsync -a "$ROOT/examples/macos/$app/" "$dir/examples/macos/$app/"
	done
	cp "$ROOT/zig-out/bin/boink" "$dir/bin/boink"
	cp -R "$ROOT/tools/roc" "$dir/tools/roc"
	# The sysroot maker: a release has no such script today (gap), so it is copied here.
	cp "$ROOT/scripts/macos-sysroot.py" "$dir/scripts/"
	note "- staged in \`$dir\`: platform (libhost.a $(du -k "$dir/platforms/macos/targets/arm64mac/libhost.a" | cut -f1) KB, variant $(cat "$dir/platforms/macos/targets/arm64mac/variant")), packages, 2 examples, boink, roc, the sysroot script. No .git, tests, .tmp, docs."
}

stubs() { # dir
	local dir=$1 target=$1/platforms/macos/targets/arm64mac sdk f roots
	local SDK_LIBS SDK_FRAMEWORKS
	# The lists of scripts/macos.sh, read from it so they cannot drift (a `stubs` command would own them).
	eval "$(grep -E '^SDK_(LIBS|FRAMEWORKS)=' "$ROOT/scripts/macos.sh")"
	sdk=$(xcrun --sdk macosx --show-sdk-path) || { note "- stubs: no SDK from xcrun"; return 1; }
	note "- stubs from $sdk ($(xcrun --sdk macosx --show-sdk-version), developer dir $(xcode-select -p))"
	for f in $SDK_LIBS; do cp "$sdk/$f" "$target/" || { note "- stubs: $f missing in the SDK"; return 1; }; done
	for f in $SDK_FRAMEWORKS; do cp "$sdk/System/Library/Frameworks/$f.framework/$f.tbd" "$target/$f.tbd" || { note "- stubs: $f.tbd missing in the SDK"; return 1; }; done
	roots="usr/lib/libSystem.tbd $SDK_LIBS"
	for f in $SDK_FRAMEWORKS; do roots="$roots System/Library/Frameworks/$f.framework/$f.tbd"; done
	# shellcheck disable=SC2086
	python3 -I "$dir/scripts/macos-sysroot.py" "$sdk" "$dir/platforms/macos/targets/macos-sysroot" $roots
}

bundled() { # dir
	local dir=$1
	cp "$ROOT"/platforms/macos/targets/arm64mac/*.tbd "$dir/platforms/macos/targets/arm64mac/" || return 1
	cp -R "$ROOT/platforms/macos/targets/macos-sysroot" "$dir/platforms/macos/targets/macos-sysroot" || return 1
	note "- stubs and sysroot taken from the checkout's host build"
}

build() { # dir app [bare]
	local dir=$1 app=$2 bare=${3:-} exe=$1/out/$2 code=0 start end
	rm -f "$exe"
	start=$(date +%s)
	if [ "$bare" = bare ]; then
		# No Apple tool: a clean environment, no Xcode, no Command Line Tools on the search path.
		(cd "$dir" && env -i HOME="$HOME" PATH="$dir/tools/roc:/usr/bin:/bin" DEVELOPER_DIR=/nonexistent ROC="$dir/tools/roc/roc" \
			bin/boink build --output="$exe" "examples/macos/$app/app.roc") > "$dir/out/$app.build.log" 2>&1 || code=$?
	else
		(cd "$dir" && env ROC="$dir/tools/roc/roc" bin/boink build --output="$exe" "examples/macos/$app/app.roc") > "$dir/out/$app.build.log" 2>&1 || code=$?
	fi
	end=$(date +%s)
	cp "$dir/out/$app.build.log" "$ROOT/.tmp/outside/$(basename "$dir")-$app-$bare.build.log"
	if [ "$code" = 0 ] && [ -x "$exe" ]; then
		note "- build $app (${bare:-with the tools}): **built** in $((end - start)) s, $(du -k "$exe" | cut -f1) KB, sha256 $(shasum -a 256 "$exe" | cut -c1-16)"
		note "  - libraries: $(otool -L "$exe" | tail -n +2 | awk '{print $1}' | tr '\n' ' ')"
		note "  - undefined symbols: $(nm -u "$exe" | wc -l | tr -d ' ')"
	else
		note "- build $app (${bare:-with the tools}): **FAILED** (exit $code); last lines:"
		note '```'
		tail -15 "$dir/out/$app.build.log" | tee -a "$SUMMARY"
		note '```'
		return 1
	fi
}

launch() { # dir app
	local exe=$1/out/$2 code=0
	[ -x "$exe" ] || { note "- launch $2: no executable"; return 1; }
	env BOINK_TIMING=1 perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 60 "$exe" > "$1/out/$2.out" 2> "$1/out/$2.err" || code=$?
	if [ "$code" = 0 ] && grep -q '^boink-timing:' "$1/out/$2.err"; then
		note "- launch $2: **runs** (exit $code), $(grep -m1 '^boink-timing:' "$1/out/$2.err" | cut -c1-80)"
	else
		note "- launch $2: **no boink-timing line, or a failed exit** (exit $code); stderr: $(head -c 300 "$1/out/$2.err" | tr '\n' ' ')"
		return 1
	fi
}

gaps() {
	note "### What a release lacks for an outside user (checked against this checkout)"
	grep -qi macos "$ROOT/scripts/release.sh" && note "- release.sh mentions macOS" || note "- no macOS artifact: scripts/release.sh has no macOS part"
	grep -q '^stubs)' "$ROOT/scripts/macos.sh" && note "- scripts/macos.sh has a \`stubs\` command" || note "- no \`stubs\` command: the stubs and the sysroot are made only inside \`scripts/macos.sh host\`, with the engine build (needs Zig and the checkout)"
	[ -f "$ROOT/platforms/macos/targets/arm64mac/libhost.a" ] && note "- libhost.a exists only after a local build (no prebuilt libhost.a or boink binary for arm64 macOS is published)"
	[ -f "$ROOT/examples/macos/stopwatch_tpl/assets/icon.png" ] || note "- \`bundle\` needs assets/icon.png in the example and the checkout (only about_tpl has one)"
	grep -q 'xcodebuild -version' "$ROOT/scripts/macos.sh" && note "- \`scripts/macos.sh versions\` calls xcodebuild (fails under the Command Line Tools only when pipefail is on)"
	note "- a \`boink\` or \`roc\` binary downloaded with a browser is quarantined and not notarized: Gatekeeper blocks it in Terminal (see the releases job, quarantine)"
	grep -qiE 'Command Line Tools|CLT' "$ROOT/docs/RECIPES.md" && note "- RECIPES names the Command Line Tools" || note "- docs/RECIPES.md does not list what an outside build needs (macOS 15, the Command Line Tools, Zig, a Roc nightly)"
}

case ${1:-} in
stage) stage "$2" ;;
stubs) stubs "$2" ;;
bundled) bundled "$2" ;;
build) build "$2" "$3" "${4:-}" ;;
launch) launch "$2" "$3" ;;
gaps) gaps ;;
*) sed -n '2,/^# Needs/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
