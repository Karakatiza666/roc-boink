#!/usr/bin/env bash
# The macOS platform (platforms/macos, docs/TEMPLATE_TARGETS.md 3.5): the Swift host and
# the apps. Every command needs a Mac with Xcode (AppKit has no Linux SDK); the CI
# workflow .github/workflows/macos.yml runs them on a GitHub macos-15 runner.
#
#   scripts/macos.sh versions          Xcode, Swift and the macOS SDK this script uses
#   scripts/macos.sh typecheck         swiftc -typecheck of platforms/macos/host/*.swift with
#                                      the engine's module map (platforms/macos/engine/
#                                      module.modulemap), then of the test build (with
#                                      host/test/*.swift, -D BOINK_TEST); no Zig, no link
#   scripts/macos.sh host [test]       the Zig engine adapter (zig build macos-engine, native
#                                      aarch64-macos), swiftc of the host files, both into
#                                      platforms/macos/targets/arm64mac/libhost.a, and the
#                                      .tbd stubs of the Mac's own SDK that the link needs
#                                      (libobjc, the frameworks and the Swift runtime
#                                      libraries; never downloaded, never shipped)
#                                      and platforms/macos/targets/macos-sysroot (sysroot).
#                                      `test`: the test build instead (the engine's test
#                                      entries, host/test/*.swift, -D BOINK_TEST: the step
#                                      mode, BOINK_STEPS); targets/arm64mac/variant names it
#   scripts/macos.sh sysroot           platforms/macos/targets/macos-sysroot, which roc's
#                                      linker takes as -syslibroot and links every stub of:
#                                      libSystem and the stubs above with every stub they
#                                      re-export, at their SDK paths (scripts/macos-sysroot.py),
#                                      so each re-export resolves by its install name
#   scripts/macos.sh build APP         boink build of examples/macos/APP/app.roc against that
#                                      host, into .tmp/macos/APP
#   scripts/macos.sh nm EXE            the symbol check of a linked app: no undefined symbol
#                                      without a library, and each library it loads opens; then the
#                                      test code check of targets/arm64mac/libhost.a (`test_symbols`):
#                                      a release host has no symbol of host/test/*.swift and no
#                                      engine test entry, a test host has them
#   scripts/macos.sh app APP          the app built by `build APP` on the test host, in its
#                                      step mode: tests/macos/APP.steps, the transcript into
#                                      .tmp/macos/APP.out, diffed
#                                      against tests/macos/APP.out (the Linux test host's
#                                      golden), and a screenshot .tmp/macos/APP.png. The exit
#                                      status is 0, or 3 when the golden ends in `fatal:`
#   scripts/macos.sh spec APP SPEC    a spec on the test host (step M3): examples/macos/APP/specs/
#                                      SPEC.scm (an APP with no example folder: the app of app_src
#                                      and tests/spec/specs/SPEC.scm) through tests/spec/emit.roc (`--host macos
#                                      --driver`), the app built by `build APP` run on its canonical
#                                      step lines (BOINK_STEPS: the spec mode of test/Spec.swift),
#                                      the verdict lines into .tmp/macos/APP.SPEC.verdict, diffed
#                                      against examples/macos/APP/specs/SPEC.verdict (the Linux
#                                      test host's golden; scripts/spec-verdict.sh), the tree dumps
#                                      and the log in .tmp/macos/APP.SPEC.err; a `screenshot`
#                                      step writes its PNG into .tmp/macos/
#   scripts/macos.sh live APP          live HTTP (step M12): the app built by `build APP` in the step
#                                      mode, its requests going out for real to `python3 -m http.server`
#                                      on 127.0.0.1 (a free port, never the internet): a fetch, a
#                                      ping and a refused connection (port 9), then the cookies of F12 against tests/dvui/net/servers.py
#                                      (Ping with `Include` keeps them across a redirect, Fetch sends none); the `await-http` step
#                                      runs the run loop until the answers are in; the tree dumps
#                                      are checked for the badges and texts (.tmp/macos/APP.live.out)
#   scripts/macos.sh timing APP FLAGS  a timed launch (tests/macos/bench.md): the app built by
#                                      `build APP`, on the host build in targets/arm64mac (release
#                                      or test), launched with FLAGS and BOINK_TIMING=1, so it
#                                      quits after its first turn (the mount); its `boink-timing:`
#                                      line (engine, apply and layout µs, records). At most 60 s
#   scripts/macos.sh edit APP          the Edit menu (runner QA item 1): the app built by `build APP`
#                                      on the test host, on tests/macos/edit-NAME.steps (the window made
#                                      key, keys through the main menu's key equivalents, the
#                                      pasteboard, the control's value and the model's), the transcript
#                                      into .tmp/macos/APP.edit.out, diffed against tests/macos/
#                                      edit-NAME.out (a Mac-only golden: the Linux test host has no menu)
#   scripts/macos.sh menus APP         the standard menu bar: as `edit`, on tests/macos/
#                                      menus-NAME.steps (the step `menu-bar`, test/MenuSteps.swift), against
#                                      tests/macos/menus-NAME.out (a Mac-only golden)
#   scripts/macos.sh edit-mutant APP   the mutant of `edit`: the test host's Swift compiled again
#                                      without the Edit menu (Menus.swift less its `bar.addItem(
#                                      editMenuItem())` line), put in a copy of libhost.a, APP linked
#                                      with it into .tmp/macos/APP.no-edit-menu (libhost.a is put back),
#                                      and its edit steps run there: they must fail at a key
#   scripts/macos.sh ax APP            the accessibility tree (item 3): `start`, then the `ax` step
#                                      (test/Accessibility.swift) into .tmp/macos/ax/APP.ax, diffed
#                                      against tests/macos/ax/APP.ax when there is one; with none (or
#                                      with BOINK_AX_RECORD=1) the tree is recorded only, for a person
#                                      to read and copy there. The role locators of the app's specs
#                                      with no element of that role and name in the tree are reported
#   scripts/macos.sh ax-mutant APP     the mutant of `ax`: the host that names a control and not its cell
#                                      (Views.swift less its `(ax-mutant)` line) must differ from
#                                      tests/macos/ax/APP.ax, and each spec of APP must fail at a role
#                                      or label locator
#   scripts/macos.sh shot APP          screenshots (item 5): `start` and `render` with BOINK_SHOT, in the
#                                      light and the dark appearance, into .tmp/macos/shots/
#                                      APP-light.png and APP-dark.png, for a person; not compared
#   scripts/macos.sh window APP        the window (item 2), checked: `start`, `resize 800 600`,
#                                      `resize 640 480` (the content and the page take the size), then
#                                      `close` (performClose: the app must end, exit 0, after the line
#                                      `close: the app terminates`); .tmp/macos/APP.window.out
#   scripts/macos.sh windows APP       several windows (MS-W2), checked: tests/macos/windows-NAME.steps
#                                      on the test host (the steps `windows` and `close-window I` of
#                                      test/Window.swift, which fail at a missing cascade or tab group);
#                                      its `windows`, `window` and `close:` lines must equal
#                                      tests/macos/windows-NAME.want (what the Linux test host prints)
#   scripts/macos.sh window-report APP the window, reported (the job warns, it does not fail): the key view loop (`keyloop`)
#                                      after the start and after tests/macos/keyloop-NAME.steps when
#                                      there is one, with Full Keyboard Access off and on
#                                      (-AppleKeyboardUIMode 0 and 2), then `fullscreen`
#   scripts/macos.sh tab APP           the Tab order (gated): tests/macos/tab-NAME.steps, its `taborder` lines
#                                      against tests/macos/tab-NAME.out, and in a GitHub job with full
#                                      keyboard access (AppleKeyboardUIMode 3) against tab-NAME-keyboard.out
#   scripts/macos.sh tab-mutant APP    the mutant of `tab`: the host without its key view loop lines must fail it
#   scripts/macos.sh pin-mutant APP    the mutant of the pinned row (MF1): the host whose focus changes go
#                                      through the main queue must fail specs/pin.scm at expect-focused
#   scripts/macos.sh fade-in-mutant APP  the mutant of the row fade (MA1): the host whose row inserts never animate
#                                      (`[]` in place of `.effectFade`) must fail specs/fade-rows.scm at its
#                                      first `expect-appkit insertAnimated`
#   scripts/macos.sh reduce-motion-mutant APP  the mutant of the Reduce Motion substitution (MAA2): the host
#                                      whose row slides stay slides under Reduce Motion must fail
#                                      specs/row-effects.scm at its first expect-appkit insertFade 4 4
#   scripts/macos.sh swap-reduce-mutant APP  the mutant of the swap's Reduce Motion substitution (MAA3): the
#                                      host whose pushes, move-ins and reveals stay so under Reduce Motion must
#                                      fail specs/swap.scm at expect-appkit transitionFade 5 5
#   scripts/macos.sh swap-edge-mutant APP  the mutant of the swap's edge mapping (MAA3): the host that passes
#                                      top and bottom unswapped in a y-up layer must fail specs/swap.scm at
#                                      expect-appkit transitionFromBottom 2 2
#   scripts/macos.sh disclose-layout-mutant APP  the mutant of the disclosure's animated layout (MAA4a): the
#                                      host that does not lay the stack out in the animation group must fail
#                                      specs/disclose.scm at expect-appkit discloseNeighbours 2 2
#   scripts/macos.sh spring-mutant APP  the mutant of the spring timing (MAA4b): the host whose
#                                      CASpringAnimation keeps its default damping must fail
#                                      specs/spring.scm at its first expect-anim inside the settling
#   scripts/macos.sh play-reduce-mutant APP  the mutant of a loop's Reduce Motion (K5): the host whose
#                                      `play:` starts under Reduce Motion must fail specs/pulse.scm at
#                                      expect-appkit playStart 0 0
#   scripts/macos.sh keys APP          probes of the keys, reported, no golden: tests/macos/keys-NAME.steps
#                                      (`undoprobe`, test/UndoProbe.swift) into .tmp/macos/APP.keys.out, then
#                                      tests/macos/tabs-NAME.steps (`tabprobe`, test/TabProbe.swift) in two
#                                      rounds, each an app of its own, and in a GitHub job the same with
#                                      the user's AppleKeyboardUIMode 3; APP.tabs-*.out
#   scripts/macos.sh checks gated|report LIST   the lines `KIND APP` of LIST (the check lines of
#                                      ci/macos-jobs; APP `all` is every example) as the workflow's apps
#                                      job runs them, each app built once: `gated` the checked kinds,
#                                      `report` the reported ones (`checks`). A log per line,
#                                      check-KIND-APP.log
#   scripts/macos.sh bundle APP        .tmp/macos/NAME.app of the built app (NAME: APP
#                                      capitalized): Contents/MacOS/NAME, Info.plist,
#                                      Resources/AppIcon.icns (made from assets/icon.png) and
#                                      Resources/assets/ (a copy of the app's assets/); ad-hoc
#                                      signed; then `bundle-check`
#                                      URL_SCHEME=NAME adds the URL type of `NAME://` links (CFBundleURLTypes, RT13)
#   scripts/macos.sh gpu               GPU15: the runner's Metal device (none: says so and passes), then the app
#                                      of tests/macos/gpu on the test host with the GPU library of `zig build
#                                      -Dgpu macos-gpu` (GPU_DIR, default zig-out/macos-gpu): without it
#                                      (gpu-nolib.steps), beside the program and in a Frameworks folder
#                                      (gpu.steps: the groups kinds and owners), tests/macos/frame (the frame loop: frame-nolib.steps and
#                                      frame.steps, and, reported, its display link), and, reported, a surface
#   scripts/macos.sh gpu-check         `gpu` with stubs (no Mac needed): the libraries are beside the
#                                      program for the cases with them alone; with a built-in mutant
#   An app that uses core GpuDevice gets libboink_gpu.dylib and libwgpu_native.dylib (GPU_DIR) into
#   Contents/Frameworks at `bundle`, and wgpu-native's notices (GPU_LICENSES, default
#   GPU_DIR/THIRD_PARTY_LICENSES.md; both of zig build -Dgpu macos-gpu)
#   scripts/macos.sh media             the app of tests/macos/devices on the test host with the library of `zig
#                                      build macos-media` (MEDIA_DIR/aarch64-macos, default zig-out/media/aarch64-macos): without it
#                                      (devices-nolib.steps), beside the program and in a Frameworks folder
#                                      (devices.steps), what AppKit gives (devices-mac.steps), and, reported,
#                                      a sound on the real device; and counter, which has no use for the library
#   scripts/macos.sh media-check       `media` with stubs (no Mac needed), with a built-in mutant
#   scripts/macos.sh games ENGINE NAME...   the examples NAME of the rocconstein checkout ENGINE as apps
#                                      of the Mac (tests/macos/games) on the test host, with both libraries
#                                      and `zig build plugin-host`: they start, show each frame in
#                                      their window, take keys, play sound, and a save is back after a restart
#                                      (not with GAMES_STEPS=0). Then on the release host, started by `open`:
#                                      a picture that moves, also after another window covered it, and
#                                      an end by Cmd+Q and by the button of the last window
#   An app that uses core Asset, Audio, Saves or TextRaster gets libboink_media.dylib (MEDIA_DIR) into
#   Contents/Frameworks at `bundle`. One that opens assets gets libboink_packs.dylib and boink-packs.md too,
#   and one that opens the mixer libboink_audio.dylib and boink-audio.md
#   scripts/macos.sh info-plist NAME [SCHEME]   the Info.plist of NAME.app on standard output
#   scripts/macos.sh info-plist-check  the goldens of tests/macos/info/ (no Mac needed)
#   scripts/macos.sh src-check         each app built by name is an app of platforms/macos, and the
#                                      check fails with tests/boink before tests/macos (no Mac needed)
#   scripts/macos.sh deeplink          the unit test of the scheme URL mapping (Deeplink.swift, on
#                                      tests/deeplink/cases.tsv; swiftc)
#   scripts/macos.sh bundle-check APP  a file check of that bundle, no launch: the executable, the
#                                      plist (plutil -lint, the keys), the icon (a valid icns) and
#                                      every file of the app's assets/ in Resources/assets/
#
# The assets of an app (platforms/macos/host/Assets.swift) are found from ROC_ASSETS, then from
# the bundle (Contents/Resources/assets), then beside the program. `app` and `spec` set ROC_ASSETS
# to examples/macos/APP/assets (the example folder) for a program outside a bundle; BOINK_EXE=
# PROGRAM runs `spec` on another program (the bundle's executable), with the bundle's own assets.
#
# Environment: ROC (default tools/roc/roc), ZIG (default tools/zig/zig).
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
export LC_ALL=C

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ROC=${ROC:-$ROOT/tools/roc/roc}
ZIG=${ZIG:-$ROOT/tools/zig/zig}
PF=platforms/macos
TARGET=$PF/targets/arm64mac
OUT=.tmp/macos
mkdir -p "$OUT"

# The Swift host's target. The engine (build.zig), the Swift files and
# Info.plist's LSMinimumSystemVersion all say macOS 15.0, the only tested value (as upstream
# builds, for macOS 15, whose Swift runtime needs no back-deployment libraries).
SWIFT_TARGET=arm64-apple-macos15.0

# swiftc's options (as upstream scripts/src/Build.roc `swiftc_args`): no FORCE_LOAD
# symbols and no autolinked frameworks (the link inputs are exactly main.roc's
# `arm64mac` list), and no `objc_msgSend$<selector>` stubs, which only ld64 synthesizes.
# No incremental LLVM codegen: it writes an MD5 of the LLVM IR into each object
# (__LLVM,__swift_modhash), which differed between two builds of equal code (Panes.o,
# run 53003943009); without it the section is zeros (RB1, scripts/macos-repro.py).
SWIFT_FLAGS=(
	-target "$SWIFT_TARGET" -parse-as-library -module-name BoinkHost
	-Xfrontend -disable-force-load-symbols -Xfrontend -disable-autolink-frameworks
	-Xfrontend -disable-incremental-llvm-codegen
	-Xcc -fno-objc-msgsend-selector-stubs
	-I "$ROOT/$PF/engine"
)

# The .tbd stubs of main.roc's `arm64mac` inputs, by their place in the SDK.
SDK_LIBS="usr/lib/libobjc.tbd usr/lib/swift/libswiftCore.tbd usr/lib/swift/libswiftDispatch.tbd usr/lib/swift/libswiftObjectiveC.tbd"
SDK_FRAMEWORKS="AppKit CoreFoundation CoreGraphics CoreText Foundation QuartzCore UserNotifications Quartz CoreMedia AVFoundation"

sdk_path() {
	xcrun --sdk macosx --show-sdk-path 2> /dev/null || { echo "macos: no macOS SDK (xcode-select --install)" >&2; return 1; }
}

versions() {
	local v
	xcodebuild -version 2> /dev/null | tr '\n' ' ' && echo
	v=$(swiftc --version 2>&1) || { echo "macos: swiftc --version failed: $v" >&2; return 1; }
	echo "${v%%$'\n'*}"
	echo "SDK $(xcrun --sdk macosx --show-sdk-version) at $(sdk_path)"
}

typecheck() {
	local files=("$ROOT/$PF"/host/*.swift) tests=("$ROOT/$PF"/host/test/*.swift)
	swiftc -typecheck "${SWIFT_FLAGS[@]}" "${files[@]}"
	echo "macos: typecheck: ${#files[@]} files pass"
	swiftc -typecheck "${SWIFT_FLAGS[@]}" -D BOINK_TEST "${files[@]}" "${tests[@]}"
	echo "macos: typecheck of the test build: ${#files[@]} + ${#tests[@]} files pass"
}

host() { # [test]
	local variant=${1:-release} files=("$ROOT/$PF"/host/*.swift) objs sdk f
	local zig_flags=() swift_test=()
	case $variant in
	release) ;;
	test)
		files+=("$ROOT/$PF"/host/test/*.swift)
		zig_flags=(-Dmacos-test-entries)
		swift_test=(-D BOINK_TEST)
		;;
	*) echo "macos: host $variant: not release or test" >&2; return 2 ;;
	esac
	echo "macos: engine (zig build macos-engine ${zig_flags[*]:-}), $variant"
	"$ZIG" build macos-engine ${zig_flags[@]+"${zig_flags[@]}"}
	echo "macos: swiftc of ${#files[@]} host files"
	rm -rf "$OUT/host-arm64mac"
	mkdir -p "$OUT/host-arm64mac" "$TARGET"
	(cd "$OUT/host-arm64mac" && swiftc -c -O "${SWIFT_FLAGS[@]}" ${swift_test[@]+"${swift_test[@]}"} "${files[@]}")
	objs=("$OUT"/host-arm64mac/*.o)
	rm -f "$TARGET/libhost.a"
	libtool -static -o "$TARGET/libhost.a" "${objs[@]}" zig-out/lib/libboink_engine.a
	sdk=$(sdk_path)
	for f in $SDK_LIBS; do
		cp "$sdk/$f" "$TARGET/" || { echo "macos: $f is not in $sdk" >&2; return 1; }
	done
	for f in $SDK_FRAMEWORKS; do
		cp "$sdk/System/Library/Frameworks/$f.framework/$f.tbd" "$TARGET/$f.tbd" || { echo "macos: $f.tbd is not in $sdk" >&2; return 1; }
	done
	echo "$variant" > "$TARGET/variant"
	echo "macos: $TARGET/libhost.a, $variant ($(du -k "$TARGET/libhost.a" | cut -f1) KB), stubs: $(cd "$TARGET" && ls *.tbd | tr '\n' ' ')"
	sysroot
	echo "macos: libhost.a undefined symbols by owner:"
	undefined_by_owner "$TARGET/libhost.a" || echo "macos: (the count by owner failed; it is only a report)"
}

# The external symbols libhost.a leaves undefined, counted by the stub that exports them
# (the Roc app's entry points and libSystem have no stub here).
undefined_by_owner() { # lib
	local lib=$1 tbd
	# `nm -j` of an archive: a `lib.a(member.o):` line and a blank line around each member.
	nm -g -j -u "$lib" | grep -v -e ':$' -e '^$' | sort -u > "$OUT/undefined.txt"
	nm -g -j -U "$lib" | grep -v -e ':$' -e '^$' | sort -u > "$OUT/defined.txt"
	comm -23 "$OUT/undefined.txt" "$OUT/defined.txt" > "$OUT/need.txt"
	cp "$OUT/need.txt" "$OUT/left.txt"
	for tbd in "$TARGET"/*.tbd; do
		# A symbol of a stub: a quoted or bare name in its symbols, objc-classes or ivar lists.
		sed -e "s/[][,:'\"]/ /g" "$tbd" | tr -s ' \t' '\n' | sort -u > "$OUT/exports.txt"
		local n
		n=$(comm -12 "$OUT/left.txt" "$OUT/exports.txt" | wc -l | tr -d ' ')
		# An Objective-C class's symbols are _OBJC_CLASS_$_NAME and _OBJC_METACLASS_$_NAME.
		awk '/^[A-Za-z_][A-Za-z0-9_]*$/ { print "_OBJC_CLASS_$_" $0; print "_OBJC_METACLASS_$_" $0 }' "$OUT/exports.txt" | sort -u > "$OUT/classes.txt"
		n=$((n + $(comm -12 "$OUT/left.txt" "$OUT/classes.txt" | wc -l | tr -d ' ')))
		comm -23 "$OUT/left.txt" "$OUT/exports.txt" | comm -23 - "$OUT/classes.txt" > "$OUT/left2.txt"
		mv "$OUT/left2.txt" "$OUT/left.txt"
		echo "  $(basename "$tbd"): $n"
	done
	echo "  not in a stub (the Roc app, libSystem): $(wc -l < "$OUT/left.txt" | tr -d ' ')"
	sed 's/^/    /' "$OUT/left.txt"
}

sysroot() {
	local sdk roots f
	sdk=$(sdk_path)
	roots="usr/lib/libSystem.tbd $SDK_LIBS"
	for f in $SDK_FRAMEWORKS; do roots="$roots System/Library/Frameworks/$f.framework/$f.tbd"; done
	# shellcheck disable=SC2086
	python3 -I scripts/macos-sysroot.py "$sdk" "$PF/targets/macos-sysroot" $roots
}

# app_src APP: APP/app.roc of the first folder of APP_DIRS that has one. Else an app of the shared specs:
# tests/spec/APP/app_macos.roc, macos.roc or app.roc, else tests/spec/APP.roc. tests/macos is before tests/boink: tests/boink/frame is a web app.
APP_DIRS="examples/macos tests/macos tests/boink"
app_src() {
	local d
	for d in $APP_DIRS; do
		if [ -f "$d/$1/app.roc" ]; then echo "$d/$1/app.roc"; return; fi
	done
	for d in app_macos macos app; do
		if [ -f "tests/spec/$1/$d.roc" ]; then echo "tests/spec/$1/$d.roc"; return; fi
	done
	echo "tests/spec/$1.roc"
}

# Every app that this script or ci/macos-jobs builds by name, and each app of tests/macos, resolves to
# an app of the macOS platform: the Mac jobs build the targets of no other platform.
src_check() {
	local app src n=0 bad=0
	for app in $({
		sed -n 's/^[[:space:]]*build \([a-z0-9_]*\)$/\1/p' scripts/macos.sh
		sed -n 's/#.*//; s/^\(app\|bundle\|live\|release\|shot\|window\|windows\|tab\|edit\|spec\|[a-z-]*-mutant\|ax\|keys\) \([a-z0-9_]*\).*/\2/p' ci/macos-jobs
		for src in tests/macos/*/app.roc; do basename "${src%/app.roc}"; done
	} | grep -vx all | sort -u); do
		src=$(app_src "$app")
		n=$((n + 1))
		grep -qs 'platform "\(\.\./\)*platforms/macos/main\.roc"' "$src" ||
			{ echo "macos: FAIL src-check: $app is $src, which is not an app of platforms/macos"; bad=1; }
	done
	[ $bad -eq 0 ] || return 1
	echo "macos: src-check: pass ($n apps of platforms/macos)"
}

build() { # app
	local app=$1 exe=$ROOT/$OUT/$1 src
	src=$(app_src "$app")
	[ -f "$src" ] || { echo "macos: no $src" >&2; return 1; }
	[ -f "$TARGET/libhost.a" ] || { echo "macos: no $TARGET/libhost.a (scripts/macos.sh host)" >&2; return 1; }
	[ -x zig-out/bin/boink ] || "$ZIG" build boink
	[ -e "$PF/targets/macos-sysroot" ] || sysroot
	mkdir -p "$OUT"
	rm -f "$exe"
	ROC=$ROC zig-out/bin/boink build --output="$exe" "$src"
	[ -f "$exe" ] || { echo "macos: boink build made no $exe" >&2; return 1; }
	echo "macos: $exe ($(du -k "$exe" | cut -f1) KB): $(file -b "$exe")"
}

nm_check() { # exe
	local exe=$1 bad=0 lib libs
	[ -f "$exe" ] || { echo "macos: no $exe" >&2; return 1; }
	# `nm -m` names the library of each undefined symbol `(from libX)`; one without it
	# (`dynamically looked up`, or none) is missing.
	nm -m "$exe" > "$OUT/nm-m.txt" || { echo "macos: FAIL nm: nm -m $exe failed"; return 1; }
	grep '(undefined)' "$OUT/nm-m.txt" > "$OUT/imports.txt" || { echo "macos: FAIL nm: nm -m $exe lists no undefined symbol (every app has some)"; return 1; }
	echo "macos: nm: $(wc -l < "$OUT/imports.txt" | tr -d ' ') undefined symbols, by library:"
	sed -n 's/.*(from \([^)]*\)).*/\1/p' "$OUT/imports.txt" | sort | uniq -c | sed 's/^/  /'
	if grep -v '(from ' "$OUT/imports.txt" > "$OUT/missing.txt"; then
		echo "macos: FAIL nm: undefined symbols with no library:"
		sed 's/^/  /' "$OUT/missing.txt"
		bad=1
	fi
	otool -L "$exe" > "$OUT/otool-L.txt" || { echo "macos: FAIL nm: otool -L $exe failed"; return 1; }
	libs=$(awk 'NR > 1 { print $1 }' "$OUT/otool-L.txt")
	[ -n "$libs" ] || { echo "macos: FAIL nm: otool -L $exe lists no library"; return 1; }
	# Each library the app loads is on this Mac (in the dyld shared cache: dlopen, not a file test).
	while read -r lib; do
		if python3 -I -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$lib" 2> /dev/null; then
			echo "  loads $lib"
		else
			echo "macos: FAIL nm: $lib does not open"
			bad=1
		fi
	done <<< "$libs"
	test_symbols || bad=1
	[ $bad -eq 0 ] && echo "macos: nm: pass"
	return $bad
}

# The test build's code in the host library (test hooks add 0 B to a release build): a release
# libhost.a has no symbol of scripts/macos-test-symbols.txt, and a test one has each of them, or
# the list is stale and the release check proves nothing (scripts/macos-test-symbols.sh).
test_symbols() {
	local lib=$TARGET/libhost.a variant
	variant=$(cat "$TARGET/variant" 2> /dev/null || echo none)
	case $variant in
	release) TMPDIR=${TMPDIR:-$ROOT/$OUT} scripts/macos-test-symbols.sh release "$lib" ;;
	test) TMPDIR=${TMPDIR:-$ROOT/$OUT} scripts/macos-test-symbols.sh control "$lib" ;;
	*) echo "macos: FAIL test code: $lib is the $variant build, not release or test" >&2; return 1 ;;
	esac
}

# The ROC_ASSETS word for a program: the app's assets/ in the example folder; nothing for a
# program inside a bundle (it finds its own Resources/assets) or for an app without assets/.
assets_of() { # app exe
	case $2 in
	*.app/Contents/MacOS/*) return 0 ;;
	esac
	[ -z "${TEST_ASSETS:-}" ] || { echo "ROC_ASSETS=$TEST_ASSETS"; return 0; }
	[ -d "examples/macos/$1/assets" ] && echo "ROC_ASSETS=$ROOT/examples/macos/$1/assets"
	return 0
}

# The step mode of the test host (scripts/macos.sh host test) on a built app.
app() { # app
	local app=$1 exe=$ROOT/$OUT/$1 name=$1 code=0 want=0
	local steps=tests/macos/$name.steps golden=tests/macos/$name.out
	[ -x "$exe" ] || { echo "macos: no $exe (scripts/macos.sh build $app)" >&2; return 1; }
	[ "$(cat "$TARGET/variant" 2> /dev/null)" = test ] || { echo "macos: $TARGET/libhost.a is not the test build (scripts/macos.sh host test)" >&2; return 1; }
	[ -f "$steps" ] && [ -f "$golden" ] || { echo "macos: no $steps or $golden" >&2; return 1; }
	rm -f "$OUT/$app.out" "$OUT/$app.err" "$OUT/$app.png"
	# At most 120 s (macOS has no timeout(1)): perl's alarm ends the app.
	env -u ROC_ASSETS $(assets_of "$app" "$exe") BOINK_STEPS="$ROOT/$steps" BOINK_SHOT="$ROOT/$OUT/$app.png" \
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 120 "$exe" > "$OUT/$app.out" 2> "$OUT/$app.err" || code=$?
	echo "macos: app $app: exit $code, transcript $OUT/$app.out ($(wc -l < "$OUT/$app.out" | tr -d ' ') lines)"
	if [ -s "$OUT/$app.err" ]; then
		echo "macos: app $app: stderr:"
		sed -n '1,100s/^/  /p' "$OUT/$app.err"
	fi
	[ -f "$OUT/$app.png" ] && echo "macos: app $app: screenshot $OUT/$app.png ($(du -k "$OUT/$app.png" | cut -f1) KB)"
	# The stack probes of the app's code (M9): a frame over a page calls ___chkstk_darwin.
	# Task stacks have a 256 KiB guard, so only a frame over 256 KiB needs one to fault there.
	echo "macos: app $app: ___chkstk_darwin call sites: $(otool -tV "$exe" | grep -c 'bl.*___chkstk_darwin' || true)"
	if ! diff -u "$golden" "$OUT/$app.out"; then
		echo "macos: FAIL app $app: the transcript differs from $golden"
		return 1
	fi
	# A golden that ends in a host stop (`fatal:`) wants the exit status 3.
	case $(tail -n 1 "$golden") in "fatal: "*) want=3 ;; esac
	[ "$code" -eq "$want" ] || { echo "macos: FAIL app $app: exit $code, want $want"; return 1; }
	echo "macos: app $app: pass (the transcript equals $golden)"
}

# A timed launch: BOINK_TIMING=1 quits the app after its first turn (Host.swift `turnTiming`).
timing() { # app flags
	local app=$1 flags=$2 exe=$ROOT/$OUT/$1 code=0
	[ -x "$exe" ] || { echo "macos: no $exe (scripts/macos.sh build $app)" >&2; return 1; }
	# At most 60 s (macOS has no timeout(1)): perl's alarm ends the app.
	env -u ROC_ASSETS $(assets_of "$app" "$exe") BOINK_TIMING=1 \
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 60 "$exe" $flags > "$OUT/$app.timing.out" 2> "$OUT/$app.timing.err" || code=$?
	echo "macos: timing $app ($(cat "$TARGET/variant") build, flags '$flags'): exit $code"
	if ! grep '^boink-timing:' "$OUT/$app.timing.err"; then
		sed -n '1,40s/^/  /p' "$OUT/$app.timing.err"
		echo "macos: FAIL timing $app: no boink-timing line"
		return 1
	fi
	[ "$code" -eq 0 ] || { echo "macos: FAIL timing $app: exit $code"; return 1; }
}

# Live HTTP (step M12): requests of the app go to a local `python3 -m http.server` for real
# (URLSession), and the answers come back through the engine. The Linux test host has no
# transport, so the checks are on the dumps here, not a golden.
live() { # app
	local app=$1 exe=$ROOT/$OUT/$1 www=$ROOT/$OUT/live-www
	local steps=$ROOT/$OUT/$1.live.steps out=$ROOT/$OUT/$1.live.out port server code=0 url i bad=0
	[ -x "$exe" ] || { echo "macos: no $exe (scripts/macos.sh build $app)" >&2; return 1; }
	[ "$(cat "$TARGET/variant" 2> /dev/null)" = test ] || { echo "macos: $TARGET/libhost.a is not the test build (scripts/macos.sh host test)" >&2; return 1; }
	rm -rf "$www"
	mkdir -p "$www"
	printf 'Hello, world.' > "$www/hello.txt"
	port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
	(cd "$www" && exec python3 -m http.server "$port" --bind 127.0.0.1 > "$ROOT/$OUT/live-server.log" 2>&1) &
	server=$!
	url=http://127.0.0.1:$port/hello.txt
	for i in $(seq 1 50); do
		curl -s -o /dev/null "$url" && break
		sleep 0.2
	done
	# The cookie server (F12): /setcookie?c=SET-COOKIE&to=URL answers 302 with a cookie, /cookies shows the
	# request's Cookie header (tests/dvui/net/servers.py, the server of the other hosts' cookie tests).
	rm -f "$ROOT/$OUT/live-cookie.port"
	python3 "$ROOT/tests/dvui/net/servers.py" http "$ROOT/$OUT/live-cookie.port" > "$ROOT/$OUT/live-cookie-server.log" 2>&1 &
	cookie_server=$!
	for i in $(seq 1 50); do
		[ -s "$ROOT/$OUT/live-cookie.port" ] && break
		sleep 0.2
	done
	cport=$(cat "$ROOT/$OUT/live-cookie.port" 2> /dev/null)
	cookies_url=http://127.0.0.1:${cport:-0}
	cat > "$steps" <<-EOF
		start
		fill text-field "$url"
		submit form
		await-http
		dump
		click button "Ping"
		await-http
		dump
		fill text-field "http://127.0.0.1:9/"
		submit form
		await-http
		dump
		fill text-field "$cookies_url/setcookie?c=a%3D1&to=/cookies"
		click button "Ping"
		await-http
		dump
		fill text-field "$cookies_url/setcookie?c=bb%3D22&to=/cookies"
		click button "Ping"
		await-http
		dump
		fill text-field "$cookies_url/cookies"
		submit form
		await-http
		dump
	EOF
	rm -f "$out" "$ROOT/$OUT/$app.live.err"
	env -u ROC_ASSETS BOINK_STEPS="$steps" perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 90 "$exe" > "$out" 2> "$ROOT/$OUT/$app.live.err" || code=$?
	kill "$server" "$cookie_server" 2> /dev/null || true
	echo "macos: live $app: exit $code, transcript $out ($(wc -l < "$out" | tr -d ' ') lines), server log:"
	sed -n '1,10s/^/  /p' "$ROOT/$OUT/live-server.log"
	[ -s "$ROOT/$OUT/$app.live.err" ] && { echo "macos: live $app: stderr:"; sed -n '1,60s/^/  /p' "$ROOT/$OUT/$app.live.err"; }
	# The first fetch: the badge, the size and the URL, the preview; then the ping; then a refused connection.
	# Then the cookies (F12): Ping keeps them (`Include`): the 302 sets a=1 and the redirect carries it ("cookie: a=1",
	# 11 bytes); the next Ping sends it again with the new one ("cookie: a=1; bb=22", 18 bytes); Fetch never sends one
	# ("cookie:", 8 bytes with the space the server writes).
	for want in '"200"' "\"#1: 13 bytes from $url\"" '"Hello, world."' '"Ping: 200, 13 bytes"' '"NETWORK"' '"Ping: 200, 11 bytes"' '"Ping: 200, 18 bytes"' "\"#3: 8 bytes from $cookies_url/cookies\""; do
		if grep -qF -- "$want" "$out"; then echo "  ok   the dumps have $want"; else echo "  FAIL the dumps lack $want"; bad=1; fi
	done
	[ "$code" -eq 0 ] || { echo "macos: FAIL live $app: exit $code"; return 1; }
	[ $bad -eq 0 ] || { echo "macos: FAIL live $app"; return 1; }
	echo "macos: live $app: pass"
}

# A spec of an app (examples/macos/APP/specs/SPEC.scm) in the spec mode of the test host.
spec() { # app spec
	local app=$1 name=$2 exe=${BOINK_EXE:-$ROOT/$OUT/$1} code=0 tag=${SPEC_TAG:-}
	local scm=examples/macos/$app/specs/$name.scm work=$OUT/spec-$app-$name$tag
	[ -d "examples/macos/$app" ] || scm=tests/spec/specs/$name.scm
	local verdict=$OUT/$app.$name$tag.verdict err=$OUT/$app.$name$tag.err
	[ -f "$scm" ] || { echo "macos: no $scm" >&2; return 1; }
	[ -x "$exe" ] || { echo "macos: no $exe (scripts/macos.sh build $app)" >&2; return 1; }
	[ "$(cat "$TARGET/variant" 2> /dev/null)" = test ] || { echo "macos: $TARGET/libhost.a is not the test build (scripts/macos.sh host test)" >&2; return 1; }
	# The canonical step lines: the Roc emitter of packages/spec, built once.
	if [ ! -x "$OUT/emit" ]; then
		"$ROC" build $ROC_LOWER --output="$OUT/emit" tests/spec/emit.roc || { echo "macos: tests/spec/emit.roc did not build" >&2; return 1; }
	fi
	rm -rf "$work" "$verdict" "$err"
	mkdir -p "$work"
	"$OUT/emit" --host macos --driver --out "$work" "$scm" || { echo "macos: emit failed" >&2; return 1; }
	if [ -f "$work/$name.refused" ]; then
		# The runner runs nothing of the spec: its verdict lines come from Emit.driver.
		cp "$work/$name.refused" "$verdict"
	else
		# At most 120 s (macOS has no timeout(1)); exit 1 is a failed step, which the golden may expect.
		env -u ROC_ASSETS $(assets_of "$app" "$exe") BOINK_STEPS="$ROOT/$work/$name.txt" BOINK_SHOT_DIR="$ROOT/$OUT" \
			perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 120 "$exe" > "$verdict" 2> "$err" || code=$?
		if [ "$code" -gt 1 ]; then
			cat "$verdict"
			sed -n '1,100s/^/  /p' "$err"
			echo "macos: FAIL spec $app $name: the runner exited $code"
			return 1
		fi
	fi
	echo "macos: spec $app $name: exit $code, $(tail -1 "$verdict")"
	# AppKit reports a table operation made inside another as "reentrant" (step M4, M6).
	if grep -qi 'reentrant' "$err"; then
		grep -i -m 5 'reentrant' "$err"
		echo "macos: FAIL spec $app $name: AppKit reported a reentrant table operation"
		return 1
	fi
	if [ -s "$err" ]; then
		echo "macos: spec $app $name: stderr (dumps and log):"
		sed -n '1,100s/^/  /p' "$err"
	fi
	if ! scripts/spec-verdict.sh macos "$scm" "$verdict"; then
		echo "macos: FAIL spec $app $name: the verdict lines differ from the golden"
		return 1
	fi
	echo "macos: spec $app $name: pass (the verdict lines equal ${scm%.scm}.verdict)"
}

# A step list on the test host: the app built by `build APP` (or BOINK_EXE), STEPS (a file),
# the transcript into OUT and stderr beside it (.err for .out); extra words are the program's
# arguments (AppKit reads `-AppleKeyboardUIMode 2` as a default). At most 120 s.
run_steps() { # app steps out [args...]
	local app=$1 steps=$2 out=$3 exe=${BOINK_EXE:-$ROOT/$OUT/$1}
	shift 3
	[ -x "$exe" ] || { echo "macos: no $exe (scripts/macos.sh build $app)" >&2; return 2; }
	[ "$(cat "$TARGET/variant" 2> /dev/null)" = test ] || { echo "macos: $TARGET/libhost.a is not the test build (scripts/macos.sh host test)" >&2; return 2; }
	rm -f "${out:?}" "${out%.out}.err"
	env -u ROC_ASSETS $(assets_of "$app" "$exe") BOINK_STEPS="$steps" \
		perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "${STEPS_LIMIT:-120}" "$exe" "$@" > "$out" 2> "${out%.out}.err"
}

# The stderr of a run, into the log.
show_err() { # file what
	[ -s "$1" ] || return 0
	echo "macos: $2: stderr:"
	sed -n '1,100s/^/  /p' "$1"
}

# The Edit menu (`edit`, item 1) and the menu bar (`menus`): Mac-only goldens.
menu_golden() { # edit|menus app
	local kind=$1 app=$2 name=$2 code=0
	local steps=tests/macos/$kind-$name.steps golden=tests/macos/$kind-$name.out out=$OUT/$2.$1.out
	[ -f "$steps" ] && [ -f "$golden" ] || { echo "macos: no $steps or $golden" >&2; return 1; }
	run_steps "$app" "$ROOT/$steps" "$out" || code=$?
	echo "macos: $kind $app: exit $code, transcript $out ($(wc -l < "$out" | tr -d ' ') lines)"
	show_err "$OUT/$app.$kind.err" "$kind $app"
	if ! diff -u "$golden" "$out"; then
		echo "macos: FAIL $kind $app: the transcript differs from $golden"
		return 1
	fi
	[ "$code" -eq 0 ] || { echo "macos: FAIL $kind $app: exit $code"; return 1; }
	echo "macos: $kind $app: pass (the transcript equals $golden)"
}

# The mutant of `edit`: the test host without the Edit menu must fail the edit steps.
# mutant_exe APP FILE TEXT COUNT EXE: APP linked into EXE with the test host whose host/FILE has its
# COUNT lines that hold TEXT taken out (a mutant of a gated check); libhost.a is put back.
mutant_exe() {
	local app=$1 file=$2 line=$3 count=$4 exe=$5 m=$ROOT/$OUT/mutant lib=$ROOT/$TARGET/libhost.a f dup code=0
	[ "$(cat "$TARGET/variant" 2> /dev/null)" = test ] || { echo "macos: $TARGET/libhost.a is not the test build (scripts/macos.sh host test)" >&2; return 1; }
	[ "$(grep -cF "$line" "$PF/host/$file")" = "$count" ] || { echo "macos: FAIL mutant: $file has not $count lines '$line' to take out"; return 1; }
	rm -rf "${m:?}"
	mkdir -p "$m/src/test" "$m/obj" "$m/members"
	cp "$PF"/host/*.swift "$m/src/"
	cp "$PF"/host/test/*.swift "$m/src/test/"
	grep -vF "$line" "$PF/host/$file" > "$m/src/$file"
	echo "macos: mutant: swiftc of the test host without the lines '$line' of $file"
	(cd "$m/obj" && swiftc -c -O "${SWIFT_FLAGS[@]}" -D BOINK_TEST "$m"/src/*.swift "$m"/src/test/*.swift)
	# The members of libhost.a (the host's objects and the engine's), the host's replaced.
	dup=$(ar -t "$lib" | sort | uniq -d)
	[ -z "$dup" ] || { echo "macos: FAIL mutant: libhost.a has members of one name: $dup"; return 1; }
	(cd "$m/members" && ar -x "$lib")
	rm -f "${m:?}"/members/__.SYMDEF*
	# The Zig archive's members carry no file mode: ar extracts them with no permission at all.
	chmod u+rw "$m"/members/*
	for f in "$m"/obj/*.o; do
		[ -f "$m/members/$(basename "$f")" ] || { echo "macos: FAIL mutant: $(basename "$f") is not a member of libhost.a"; return 1; }
		cp "$f" "$m/members/"
	done
	libtool -static -o "$m/libhost.a" "$m"/members/*
	echo "macos: mutant: $m/libhost.a ($(ls "$m"/members | wc -l | tr -d ' ') members)"
	# APP linked with the mutant: libhost.a is swapped for the build and put back (also on an exit).
	cp "$lib" "$m/libhost.orig.a"
	trap 'cp "'"$m"'/libhost.orig.a" "'"$lib"'"' EXIT
	cp "$m/libhost.a" "$lib"
	rm -f "${exe:?}"
	ROC=$ROC zig-out/bin/boink build --no-cache --output="$exe" "examples/macos/$app/app.roc" || code=$?
	cp "$m/libhost.orig.a" "$lib"
	trap - EXIT
	cmp -s "$lib" "$m/libhost.orig.a" || { echo "macos: FAIL mutant: libhost.a was not put back"; return 1; }
	[ "$code" -eq 0 ] && [ -x "$exe" ] || { echo "macos: FAIL mutant: the mutant did not build (exit $code)"; return 1; }
}

edit_mutant() { # app
	local app=$1 name=$1 exe=$ROOT/$OUT/$1.no-edit-menu code=0
	[ -f "tests/macos/edit-$name.steps" ] || { echo "macos: no tests/macos/edit-$name.steps" >&2; return 1; }
	mutant_exe "$app" Menus.swift 'bar.addItem(editMenuItem())' 1 "$exe" || return 1
	code=0
	BOINK_EXE=$exe run_steps "$app" "$ROOT/tests/macos/edit-$name.steps" "$OUT/$app.mutant.out" || code=$?
	show_err "$OUT/$app.mutant.err" "edit-mutant $app"
	if [ "$code" -ne 0 ] && grep -q '^FAIL: key .*: no enabled menu item took it$' "$OUT/$app.mutant.out"; then
		echo "macos: edit-mutant $app: killed (exit $code: $(grep -m1 '^FAIL:' "$OUT/$app.mutant.out"))"
		return 0
	fi
	echo "macos: FAIL edit-mutant $app: the edit steps did not fail at a key without the Edit menu (exit $code):"
	sed 's/^/  /' "$OUT/$app.mutant.out" | tail -20
	return 1
}

# The role locators of the app's specs with no element of that role and name in an ax tree
# (a report: a locator may name an element that only a later step makes).
spec_roles() { # app ax
	local scms=()
	shopt -s nullglob
	scms=("examples/macos/$1/specs/"*.scm)
	shopt -u nullglob
	[ ${#scms[@]} -gt 0 ] || return 0
	python3 -I - "$2" "${scms[@]}" << 'EOF'
import re, sys
roles = {"button": ["button"], "checkbox": ["checkbox"], "textbox": ["textfield", "textarea"],
         "slider": ["slider"], "combobox": ["popupbutton", "combobox"], "listbox": ["popupbutton", "combobox", "list"],
         "radiogroup": ["radiogroup", "tabgroup"], "tablist": ["radiogroup", "tabgroup"],
         "progressbar": ["progressindicator"], "img": ["image"], "separator": ["splitter"],
         "list": ["table", "list", "outline"], "listitem": ["row"]}
have = set()
for line in open(sys.argv[1], encoding="utf-8"):
    if line.lstrip().startswith("#"):
        continue
    m = re.match(r'\s*([a-z]+)(?:\.[a-z]+)?(?: ("(?:[^"\\]|\\.)*"))?', line)
    if m:
        have.add((m.group(1), m.group(2)))
        have.add((m.group(1), None))
seen = set()
for scm in sys.argv[2:]:
    for m in re.finditer(r'\(role ([a-z]+) :name ("(?:[^"\\]|\\.)*")', open(scm, encoding="utf-8").read()):
        role, name = m.group(1), m.group(2)
        if (role, name) in seen:
            continue
        seen.add((role, name))
        want = None if name == '""' else name
        if not any((r, want) in have for r in roles.get(role, [])):
            print(f"  note: no element of role {'|'.join(roles.get(role, ['?']))} named {name} after the start (spec locator role {role})")
EOF
}

# The accessibility tree (item 3). EXE: a mutant's program instead of the app's (its tree is APP.mutant.ax).
ax() { # app [exe]
	local app=$1 exe=${2:-} code=0 tag=${2:+.mutant}
	local golden=tests/macos/ax/$1.ax out=$OUT/ax/$1$tag.ax steps=$ROOT/$OUT/ax.steps
	mkdir -p "$OUT/ax"
	printf 'start\nax\n' > "$steps"
	BOINK_EXE=${exe:-${BOINK_EXE:-$ROOT/$OUT/$app}} run_steps "$app" "$steps" "$OUT/$app.ax$tag.out" || code=$?
	show_err "$OUT/$app.ax$tag.err" "ax $app"
	if [ "$code" -ne 0 ] || ! grep -qx '> ax' "$OUT/$app.ax$tag.out"; then
		sed 's/^/  /' "$OUT/$app.ax$tag.out" | tail -20
		echo "macos: FAIL ax $app: the run failed (exit $code)"
		return 1
	fi
	sed '1,/^> ax$/d' "$OUT/$app.ax$tag.out" > "$out"
	echo "macos: ax $app: $(wc -l < "$out" | tr -d ' ') lines, $(grep -c ' unnamed$' "$out" || true) unnamed controls, the tree:"
	sed 's/^/  /' "$out"
	spec_roles "$app" "$out"
	if [ -f "$golden" ] && [ -z "${BOINK_AX_RECORD:-}" ]; then
		if ! diff -u "$golden" "$out"; then
			echo "macos: FAIL ax $app: the tree differs from $golden"
			return 1
		fi
		echo "macos: ax $app: pass (the tree equals $golden)"
	else
		echo "macos: ax $app: recorded, not compared (no $golden): read $out in the artifact, then copy it there"
	fi
}

# The mutant of `ax` (AX4): the test host that names a control but not its cell (Views.swift less
# its `(ax-mutant)` line, as 5dab6051 was) must fail the tree against its golden, and each spec
# of the app must fail at a role or label locator (Spec.swift reads the element's name).
ax_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-cell-name scm name bad=0
	[ -f "tests/macos/ax/$app.ax" ] || { echo "macos: FAIL ax-mutant $app: no tests/macos/ax/$app.ax"; return 1; }
	mutant_exe "$app" Views.swift '(ax-mutant)' 1 "$exe" || return 1
	if ax "$app" "$exe" > "$OUT/$app.ax-mutant.log" 2>&1; then
		sed 's/^/  /' "$OUT/$app.ax-mutant.log" | tail -30
		echo "macos: FAIL ax-mutant $app: the tree equals the golden without the cell's name"
		return 1
	fi
	grep -q '^macos: FAIL ax .* differs' "$OUT/$app.ax-mutant.log" || { sed 's/^/  /' "$OUT/$app.ax-mutant.log" | tail -30; echo "macos: FAIL ax-mutant $app: it failed, but not at the tree"; return 1; }
	echo "macos: ax-mutant $app: the tree killed; its diff:"
	sed -n '/^[-+][^-+]/s/^/  /p' "$OUT/$app.ax-mutant.log"
	for scm in "examples/macos/$app/specs/"*.scm; do
		[ -f "$scm" ] || continue
		name=$(basename "$scm" .scm)
		BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" "$name" > "$OUT/$app.$name.ax-mutant.log" 2>&1 || true
		if grep -Eq '^fail [0-9]+ [a-z-]+ (role [a-z]+|label) "' "$OUT/$app.$name.mutant.verdict" 2> /dev/null; then
			echo "macos: ax-mutant $app: spec $name killed ($(grep -m1 '^fail ' "$OUT/$app.$name.mutant.verdict")); its verdict lines:"
			sed 's/^/  /' "$OUT/$app.$name.mutant.verdict"
		else
			sed 's/^/  /' "$OUT/$app.$name.ax-mutant.log" | tail -30
			echo "macos: FAIL ax-mutant $app: spec $name did not fail at a role or label locator"
			bad=1
		fi
	done
	return $bad
}

# Screenshots (item 5), for a person.
shot() { # app
	local app=$1 steps=$ROOT/$OUT/shot.steps look png code bad=0
	mkdir -p "$OUT/shots"
	printf 'start\nrender\n' > "$steps"
	for look in light dark; do
		code=0
		png=$OUT/shots/$app-$look.png
		rm -f "${png:?}"
		BOINK_APPEARANCE=$look BOINK_SHOT=$ROOT/$png run_steps "$app" "$steps" "$OUT/$app.shot-$look.out" || code=$?
		show_err "$OUT/$app.shot-$look.err" "shot $app $look"
		if [ -f "$png" ]; then
			echo "macos: shot $app $look: $png ($(du -k "$png" | cut -f1) KB), exit $code"
		else
			sed 's/^/  /' "$OUT/$app.shot-$look.out" | tail -10
			echo "macos: FAIL shot $app $look: no screenshot (exit $code)"
			bad=1
		fi
	done
	return $bad
}

# The window (item 2), checked: two resizes, then close.
window() { # app
	local app=$1 out=$OUT/$1.window.out steps=$ROOT/$OUT/window.steps code=0
	printf 'start\nresize 800 600\nresize 640 480\nclose\n' > "$steps"
	run_steps "$app" "$steps" "$out" || code=$?
	echo "macos: window $app: exit $code, transcript:"
	sed 's/^/  /' "$out"
	show_err "$OUT/$app.window.err" "window $app"
	if grep -q '^FAIL' "$out"; then echo "macos: FAIL window $app: a step failed"; return 1; fi
	[ "$(tail -1 "$out")" = "close: the app terminates" ] || { echo "macos: FAIL window $app: the last line is not 'close: the app terminates'"; return 1; }
	[ "$code" -eq 0 ] || { echo "macos: FAIL window $app: exit $code after close"; return 1; }
	echo "macos: window $app: pass (both sizes taken; the app ended with exit 0 when its window closed)"
}

# Several windows (MS-W2), checked: the window lines of the steps against the Linux test host's.
windows_check() { # app
	local app=$1 code=0
	local steps=tests/macos/windows-$1.steps want=tests/macos/windows-$1.want out=$OUT/$1.windows.out
	[ -f "$steps" ] && [ -f "$want" ] || { echo "macos: no $steps or $want" >&2; return 1; }
	run_steps "$app" "$ROOT/$steps" "$out" || code=$?
	echo "macos: windows $app: exit $code, transcript:"
	sed 's/^/  /' "$out"
	show_err "$OUT/$app.windows.err" "windows $app"
	if grep -q '^FAIL' "$out"; then echo "macos: FAIL windows $app: a step failed"; return 1; fi
	[ "$code" -eq 0 ] || { echo "macos: FAIL windows $app: exit $code"; return 1; }
	if ! grep -E '^(windows |  window |close: )' "$out" | diff -u "$want" -; then
		echo "macos: FAIL windows $app: the window lines differ from $want"
		return 1
	fi
	echo "macos: windows $app: pass (the window lines equal $want)"
}

# The window, reported: the key view loop with Full Keyboard Access off and on, and full screen.
window_report() { # app
	local app=$1 name=$1 steps=$ROOT/$OUT/keyloop.steps mode code bad=0
	{
		echo start
		echo keyloop
		if [ -f "tests/macos/keyloop-$name.steps" ]; then
			grep -v -e '^start$' -e '^#' -e '^$' "tests/macos/keyloop-$name.steps"
		fi
		echo fullscreen
	} > "$steps"
	for mode in 0 2; do
		code=0
		run_steps "$app" "$steps" "$OUT/$app.keyloop-$mode.out" -AppleKeyboardUIMode "$mode" || code=$?
		echo "macos: window-report $app, AppleKeyboardUIMode $mode: exit $code"
		grep -e '^keyloop' -e '^fullscreen' -e '^FAIL' "$OUT/$app.keyloop-$mode.out" | sed 's/^/  /' || true
		grep -e 'keyloop:' -e 'fullscreen:' -e 'key window' -e 'activation:' -e 'after 5 s:' "$OUT/$app.keyloop-$mode.err" | sed 's/^/  /' || true
		if [ "$code" -ne 0 ] || grep -q -e '^FAIL' -e '^keyloop empty' "$OUT/$app.keyloop-$mode.out" || ! grep -q '^fullscreen off' "$OUT/$app.keyloop-$mode.out"; then
			echo "macos: FAIL window-report $app, AppleKeyboardUIMode $mode: a failed step, an empty key loop, or full screen not left"
			bad=1
		fi
	done
	return $bad
}

# The probes of the keys: each must come to its end. What they say is for a person.
probe_run() { # app what steps args...
	local app=$1 what=$2 steps=$3 out=$OUT/$1.$2.out code=0
	shift 3
	run_steps "$app" "$steps" "$out" "$@" || code=$?
	echo "macos: $what $app: exit $code, what it printed:"
	sed 's/^/  /' "$out"
	show_err "$OUT/$app.$what.err" "$what $app"
	if [ "$code" -ne 0 ] || ! grep -q 'probe: end$' "$out"; then
		echo "macos: FAIL $what $app: the probe did not come to its end"
		return 1
	fi
}

# AppleKeyboardUIMode of the user as it was (empty: not set), read back.
# Tab order (gated): tests/macos/tab-NAME.steps, its `taborder` lines against tests/macos/tab-NAME.out,
# then in a GitHub job with the user's AppleKeyboardUIMode 3 against tab-NAME-keyboard.out (read
# back in the lines, put back after). EXE: a mutant's program instead of the app's.
tab() { # app [exe]
	local app=$1 name=$1 exe=${2:-} mode out golden code had= now= bad=0
	[ -f "tests/macos/tab-$name.steps" ] || { echo "macos: FAIL tab $app: no tests/macos/tab-$name.steps"; return 1; }
	for mode in plain keyboard; do
		golden=tests/macos/tab-$name.out
		if [ $mode = keyboard ]; then
			[ "${GITHUB_ACTIONS:-}" = true ] || { echo "macos: tab $app: no job: the user's AppleKeyboardUIMode is left alone, the keyboard round is not run"; break; }
			golden=tests/macos/tab-$name-keyboard.out
			had=$(defaults read -g AppleKeyboardUIMode 2> /dev/null) || had=
			# shellcheck disable=SC2064
			trap "keyboard_back '$had'" EXIT
			defaults write -g AppleKeyboardUIMode -int 3 || bad=1
			now=set
		fi
		code=0
		out=$OUT/$app.tab-$mode.out
		BOINK_EXE=${exe:-${BOINK_EXE:-$ROOT/$OUT/$app}} STEPS_LIMIT=60 run_steps "$app" "$ROOT/tests/macos/tab-$name.steps" "$out" || code=$?
		show_err "${out%.out}.err" "tab $app $mode"
		grep '^taborder' "$out" > "${out%.out}.order.out" || true
		if [ "$code" -eq 0 ] && diff -u "$golden" "${out%.out}.order.out"; then
			echo "macos: tab $app $mode: pass (the Tab order equals $golden)"
		else
			echo "macos: FAIL tab $app $mode: exit $code, or the Tab order differs from $golden"
			bad=1
		fi
	done
	if [ -n "$now" ]; then
		trap - EXIT
		keyboard_back "$had" || bad=1
	fi
	return $bad
}

# The mutant of `tab`: the test host without the key view loop's two lines of Host.swift must fail it.
tab_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-key-view-loop
	mutant_exe "$app" Host.swift '// key view loop (tab-mutant)' 2 "$exe" || return 1
	if tab "$app" "$exe" > "$OUT/$app.tab-mutant.log" 2>&1; then
		sed 's/^/  /' "$OUT/$app.tab-mutant.log" | tail -20
		echo "macos: FAIL tab-mutant $app: the Tab order passed without the key view loop"
		return 1
	fi
	grep -q '^macos: FAIL tab .* differs' "$OUT/$app.tab-mutant.log" || { sed 's/^/  /' "$OUT/$app.tab-mutant.log" | tail -20; echo "macos: FAIL tab-mutant $app: it failed, but not at the Tab order"; return 1; }
	echo "macos: tab-mutant $app: killed ($(grep -m1 '^macos: FAIL tab' "$OUT/$app.tab-mutant.log"))"
}

# The mutant of the pinned row (MF1): the test host whose list hears first-responder changes on
# the main queue (Lists.swift less its `(pin-mutant)` line), which a step run does not drain, so
# no `focusin` reaches the engine: it must fail the app's pin spec where the row must still have
# the focus.
pin_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.main-queue-focus
	mutant_exe "$app" Lists.swift '(pin-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" pin > "$OUT/$app.pin-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-focused label "Note 3"' "$OUT/$app.pin.mutant.verdict" 2> /dev/null; then
		echo "macos: pin-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.pin.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.pin-mutant.log" | tail -30
	echo "macos: FAIL pin-mutant $app: the pin spec did not fail at expect-focused label \"Note 3\""
	return 1
}

# The mutant of the row fade (MA1): the test host whose row inserts take no animation (Lists.swift
# less its `(fade-in-mutant)` line, so `insertAnimation` always gives `[]`): the fade-rows spec
# must fail where the model insert of a row with an intro is counted as an animated insert.
fade_in_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-fade-in
	mutant_exe "$app" Lists.swift '(fade-in-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" fade-rows > "$OUT/$app.fade-in-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-appkit insertAnimated 1 1' "$OUT/$app.fade-rows.mutant.verdict" 2> /dev/null; then
		echo "macos: fade-in-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.fade-rows.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.fade-in-mutant.log" | tail -30
	echo "macos: FAIL fade-in-mutant $app: the fade-rows spec did not fail at expect-appkit insertAnimated 1 1"
	return 1
}

# The mutant of the Reduce Motion substitution (MAA2): the test host whose row kinds keep their
# slide or gap under Reduce Motion (Anim.swift less its `(reduce-motion-mutant)` line): the
# row-effects spec must fail where the reduced Add counts four fades.
reduce_motion_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-reduce-motion
	mutant_exe "$app" Anim.swift '(reduce-motion-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" row-effects > "$OUT/$app.reduce-motion-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-appkit insertFade 4 4' "$OUT/$app.row-effects.mutant.verdict" 2> /dev/null; then
		echo "macos: reduce-motion-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.row-effects.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.reduce-motion-mutant.log" | tail -30
	echo "macos: FAIL reduce-motion-mutant $app: the row-effects spec did not fail at expect-appkit insertFade 4 4"
	return 1
}

# The mutant of the swap's Reduce Motion substitution (MAA3): the test host whose swaps keep their
# push, move-in or reveal under Reduce Motion (Anim.swift less its `(swap-reduce-mutant)` line): the
# swap spec must fail where the reduced Flip counts five fades.
swap_reduce_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-swap-reduce
	mutant_exe "$app" Anim.swift '(swap-reduce-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" swap > "$OUT/$app.swap-reduce-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-appkit transitionFade 5 5' "$OUT/$app.swap.mutant.verdict" 2> /dev/null; then
		echo "macos: swap-reduce-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.swap.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.swap-reduce-mutant.log" | tail -30
	echo "macos: FAIL swap-reduce-mutant $app: the swap spec did not fail at expect-appkit transitionFade 5 5"
	return 1
}

# The mutant of the swap's edge mapping (MAA3): the test host that passes `.fromTop` for a swap
# from the top in a y-up layer (Anim.swift less its `(swap-edge-mutant)` line): the swap spec must
# fail where it counts two swaps from the top as `.fromBottom`.
swap_edge_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-swap-edge
	mutant_exe "$app" Anim.swift '(swap-edge-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" swap > "$OUT/$app.swap-edge-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-appkit transitionFromBottom 2 2' "$OUT/$app.swap.mutant.verdict" 2> /dev/null; then
		echo "macos: swap-edge-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.swap.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.swap-edge-mutant.log" | tail -30
	echo "macos: FAIL swap-edge-mutant $app: the swap spec did not fail at expect-appkit transitionFromBottom 2 2"
	return 1
}

# The mutant of the disclosure's animated layout (MAA4a): the test host whose animation group
# changes `isHidden` and does not lay the stack out (Anim.swift less its `(disclose-layout-mutant)`
# line): no neighbour moves in the group, so the disclose spec must fail at its first
# `discloseNeighbours`.
disclose_layout_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-disclose-layout
	mutant_exe "$app" Anim.swift '(disclose-layout-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" disclose > "$OUT/$app.disclose-layout-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-appkit discloseNeighbours 2 2' "$OUT/$app.disclose.mutant.verdict" 2> /dev/null; then
		echo "macos: disclose-layout-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.disclose.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.disclose-layout-mutant.log" | tail -30
	echo "macos: FAIL disclose-layout-mutant $app: the disclose spec did not fail at expect-appkit discloseNeighbours 2 2"
	return 1
}

# The mutant of the spring timing (MAA4b): the test host whose `CASpringAnimation` keeps Core
# Animation's default damping (Anim.swift less its `(spring-mutant)` line): the spring of the
# spec (damping 15) moves faster and further, so the spring spec must fail at its first sample
# inside the settling, `expect-anim text "Card" "dy=14.04"`.
spring_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-spring-damping
	mutant_exe "$app" Anim.swift '(spring-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" spring > "$OUT/$app.spring-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-anim text "Card" "dy=14.04"' "$OUT/$app.spring.mutant.verdict" 2> /dev/null; then
		echo "macos: spring-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.spring.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.spring-mutant.log" | tail -30
	echo "macos: FAIL spring-mutant $app: the spring spec did not fail at expect-anim text \"Card\" \"dy=14.04\""
	return 1
}

# The mutant of a loop's Reduce Motion (K5): the test host whose `play:` starts under Reduce Motion
# (Anim.swift less its `(play-reduce-mutant)` line): the pulse spec must fail where a `Thrice` made
# under Reduce Motion starts no loop.
play_reduce_mutant() { # app
	local app=$1 exe=$ROOT/$OUT/$1.no-play-reduce
	mutant_exe "$app" Anim.swift '(play-reduce-mutant)' 1 "$exe" || return 1
	BOINK_EXE=$exe SPEC_TAG=.mutant spec "$app" pulse > "$OUT/$app.play-reduce-mutant.log" 2>&1 || true
	if grep -Eq '^fail [0-9]+ expect-appkit playStart 0 0' "$OUT/$app.pulse.mutant.verdict" 2> /dev/null; then
		echo "macos: play-reduce-mutant $app: killed ($(grep -m1 '^fail ' "$OUT/$app.pulse.mutant.verdict"))"
		return 0
	fi
	sed 's/^/  /' "$OUT/$app.play-reduce-mutant.log" | tail -30
	echo "macos: FAIL play-reduce-mutant $app: the pulse spec did not fail at expect-appkit playStart 0 0"
	return 1
}

keyboard_back() { # value
	local now
	if [ -n "$1" ]; then defaults write -g AppleKeyboardUIMode -int "$1"; else defaults delete -g AppleKeyboardUIMode; fi
	now=$(defaults read -g AppleKeyboardUIMode 2> /dev/null) || now=
	echo "macos: AppleKeyboardUIMode put back: ${now:-not set}"
	[ "$now" = "$1" ] || { echo "macos: FAIL AppleKeyboardUIMode is '$now', it was '$1'"; return 1; }
}

keys() { # app
	local app=$1 steps=tests/macos/keys-$1.steps tabs=tests/macos/tabs-$1.steps round mode had now bad=0
	[ -f "$steps" ] || { echo "macos: FAIL keys $app: no $steps" >&2; return 1; }
	probe_run "$app" keys "$ROOT/$steps" || bad=1
	[ -f "$tabs" ] || { echo "macos: FAIL keys $app: no $tabs" >&2; return 1; }
	# Each round is an app of its own, at most 30 s. `keyboard` is the round with AppleKeyboardUIMode 3
	# of the user (the argument -AppleKeyboardUIMode 2 of a process left full keyboard access false),
	# in a GitHub job only; it is read back, and put back as it was.
	for mode in plain keyboard; do
		if [ $mode = keyboard ]; then
			[ "${GITHUB_ACTIONS:-}" = true ] || { echo "macos: keys $app: no job: the user's AppleKeyboardUIMode is left alone"; break; }
			had=$(defaults read -g AppleKeyboardUIMode 2> /dev/null) || had=
			# shellcheck disable=SC2064
			trap "keyboard_back '$had'" EXIT
			defaults write -g AppleKeyboardUIMode -int 3 || bad=1
			now=$(defaults read -g AppleKeyboardUIMode 2>&1) || true
			echo "macos: keys $app: AppleKeyboardUIMode was ${had:-not set}, 3 written, read back: $now"
		fi
		for round in recalculated automatic; do
			sed "s/ROUND/$round/" "$tabs" > "$OUT/tabs.steps"
			STEPS_LIMIT=30 probe_run "$app" "tabs-$mode-$round" "$ROOT/$OUT/tabs.steps" || bad=1
			if [ $mode = keyboard ] && ! grep -q 'full keyboard access true' "$OUT/$app.tabs-$mode-$round.out"; then
				echo "macos: keys $app: the setting did NOT take: the app reports full keyboard access false, so $round says nothing about it"
			fi
		done
	done
	if [ -n "${now:-}" ]; then
		trap - EXIT
		keyboard_back "$had" || bad=1
	fi
	return $bad
}

# The examples of a word: APP, or every example for `all`.
apps_of() { # word
	local f
	if [ "$1" = all ]; then
		for f in examples/macos/*/app.roc; do case $f in *_l3/app.roc) ;; *) basename "$(dirname "$f")" ;; esac; done
	else
		echo "$1"
	fi
}

# The lines of a check list (the workflow's apps job), gated or report: each app built once
# (`gated` starts the list of built apps in .tmp/macos/checks-built, `report` goes on with it).
checks() { # gated|report list
	local tier=$1 list=$2 kind word app item fails=0 built todo=()
	[ "$tier" = report ] || : > "$OUT/checks-built"
	built=" $(tr '\n' ' ' < "$OUT/checks-built" 2> /dev/null || true)"
	while read -r kind word; do
		[ -n "$kind" ] || continue
		for app in $(apps_of "$word"); do
			case $tier/$kind in
			gated/edit | gated/edit-mutant | gated/menus | gated/ax | gated/ax-mutant | gated/window | gated/windows | gated/tab | gated/tab-mutant | gated/pin-mutant | gated/fade-in-mutant | gated/reduce-motion-mutant | gated/swap-reduce-mutant | gated/swap-edge-mutant | gated/disclose-layout-mutant | gated/spring-mutant | gated/play-reduce-mutant) todo+=("$kind $app") ;;
			report/shot) todo+=("shot $app") ;;
			report/window) todo+=("window-report $app") ;;
			report/keys) todo+=("keys $app") ;;
			gated/shot | gated/keys | report/edit | report/edit-mutant | report/menus | report/windows | report/ax | report/ax-mutant | report/tab | report/tab-mutant | report/pin-mutant | report/fade-in-mutant | report/reduce-motion-mutant | report/swap-reduce-mutant | report/swap-edge-mutant | report/disclose-layout-mutant | report/spring-mutant | report/play-reduce-mutant) ;;
			*) echo "macos: FAIL checks: unknown line '$kind $word'"; fails=$((fails + 1)) ;;
			esac
		done
	done < "$list"
	# The names the release host's check looks for are those of this test host.
	[ "$tier" = report ] || test_symbols || fails=$((fails + 1))
	for item in ${todo[@]+"${todo[@]}"}; do
		set -- $item
		echo "== $1 $2"
		case $built in *" $2 "*) ;; *)
			if ! build "$2" < /dev/null > "check-build-$2.log" 2>&1; then
				cat "check-build-$2.log"
				echo "macos: FAIL checks: $2 did not build"
				fails=$((fails + 1))
				continue
			fi
			built="$built$2 "
			echo "$2" >> "$OUT/checks-built"
		esac
		"$ROOT/scripts/macos.sh" "$1" "$2" < /dev/null 2>&1 | tee "check-$1-$2.log" || fails=$((fails + 1))
	done
	echo "macos: checks $tier: ${#todo[@]} run, $fails failed"
	[ $fails -eq 0 ]
}

# The bundle name of an app: about is About.
bundle_name() { # app
	local name=$1
	printf '%s%s' "$(printf '%s' "${name:0:1}" | tr '[:lower:]' '[:upper:]')" "${name:1}"
}

# The Info.plist of NAME.app, on standard output; SCHEME (RT13, `boink build --url-scheme=SCHEME`,
# `URL_SCHEME=SCHEME scripts/macos.sh bundle APP`) adds CFBundleURLTypes: the app opens `SCHEME://...`
# links (`application(_:open:)`, App.swift). The entry is the one zig/boink/src/urlscheme.zig writes.
info_plist() { # NAME [SCHEME]
	local name=$1 scheme=${2:-}
	cat << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>$name</string>
	<key>CFBundleIdentifier</key><string>dev.boink.$name</string>
	<key>CFBundleName</key><string>$name</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>15.0</string>
	<key>NSHighResolutionCapable</key><true/>
EOF
	if [ -n "$scheme" ]; then
		printf '\t<key>CFBundleURLTypes</key>\n\t<array>\n\t\t<dict>\n'
		printf '\t\t\t<key>CFBundleURLName</key><string>dev.boink.%s</string>\n\t\t\t<key>CFBundleURLSchemes</key>\n' "$name"
		printf '\t\t\t<array><string>%s</string></array>\n\t\t</dict>\n\t</array>\n' "$scheme"
	fi
	printf '</dict>\n</plist>\n'
}

# The goldens of info_plist (tests/macos/info/): the plain plist and the one with a URL scheme.
# A file check, no Mac needed (the macos-artifacts step).
info_plist_check() {
	local d=tests/macos/info bad=0
	info_plist Notes | cmp -s - "$d/Notes.plist" || { echo "macos: FAIL info-plist: Notes differs from $d/Notes.plist"; bad=1; }
	info_plist Notes notes | cmp -s - "$d/Notes-url.plist" || { echo "macos: FAIL info-plist: Notes with a URL scheme differs from $d/Notes-url.plist"; bad=1; }
	grep -q CFBundleURLTypes "$d/Notes.plist" && { echo "macos: FAIL info-plist: the plain plist has URL types"; bad=1; }
	[ $bad -eq 0 ] || return 1
	echo "macos: info-plist: pass (the plain plist and the one with URL types, tests/macos/info)"
}

# The unit test of the scheme URL mapping (RT13): Deeplink.swift on tests/deeplink/cases.tsv.
deeplink_test() {
	local exe=$OUT/deeplink-test
	swiftc -O -o "$exe" "$ROOT/$PF/host/Deeplink.swift" "$ROOT/$PF/host/deeplink-test/main.swift"
	"$exe" "$ROOT/tests/deeplink/cases.tsv"
}

# The libraries of hostlib/media that EXE uses, and their license lists, into the bundle DIR.
bundle_media() { # exe dir
	local texts=${MEDIA_DIR:-zig-out/media}/aarch64-macos
	uses_media "$1" || return 0
	media_libs "$2/Contents/Frameworks" || return 1
	mkdir -p "$2/Contents/Resources/licenses"
	if opens_assets "$1"; then
		packs_lib "$2/Contents/Frameworks" && cp "$texts/PACKS-LICENSES.md" "$2/Contents/Resources/licenses/boink-packs.md" || return 1
	fi
	if opens_audio "$1"; then
		audio_lib "$2/Contents/Frameworks" && cp "$texts/AUDIO-LICENSES.md" "$2/Contents/Resources/licenses/boink-audio.md" || return 1
	fi
}

# NAME.app of a built app: the program, Info.plist, the icon and the assets.
bundle() { # app
	local app=$1 exe=$ROOT/$OUT/$1 name dir src=examples/macos/$1/assets iconset size
	name=$(bundle_name "$app")
	dir=$ROOT/$OUT/$name.app
	[ -x "$exe" ] || { echo "macos: no $exe (scripts/macos.sh build $app)" >&2; return 1; }
	[ -f "$src/icon.png" ] || { echo "macos: no $src/icon.png (the icon of the bundle)" >&2; return 1; }
	rm -rf "${dir:?}"
	mkdir -p "$dir/Contents/MacOS" "$dir/Contents/Resources"
	cp "$exe" "$dir/Contents/MacOS/$name"
	cp -R "$src" "$dir/Contents/Resources/assets"
	mkdir "$dir/Contents/Resources/licenses"
	cp platforms/macos/NOTICES.md "$dir/Contents/Resources/licenses/boink.md"
	if uses_gpu "$exe"; then
		local lic=${GPU_LICENSES:-${GPU_DIR:-zig-out/macos-gpu}/THIRD_PARTY_LICENSES.md}
		[ -f "$lic" ] || { echo "macos: $app uses core GpuDevice: no $lic (zig build -Dgpu macos-gpu, or GPU_LICENSES)" >&2; return 1; }
		gpu_libs "$dir/Contents/Frameworks"
		cp "$lic" "$dir/Contents/Resources/licenses/wgpu-native.md"
	fi
	bundle_media "$exe" "$dir" || return 1
	# The icon: the sizes of an .iconset from the 1024 px PNG, then iconutil.
	iconset=$ROOT/$OUT/$name.iconset
	rm -rf "${iconset:?}"
	mkdir -p "$iconset"
	for size in 16 32 128 256 512; do
		sips -z $size $size "$src/icon.png" --out "$iconset/icon_${size}x${size}.png" > /dev/null
		sips -z $((size * 2)) $((size * 2)) "$src/icon.png" --out "$iconset/icon_${size}x${size}@2x.png" > /dev/null
	done
	iconutil -c icns "$iconset" -o "$dir/Contents/Resources/AppIcon.icns"
	info_plist "$name" "${URL_SCHEME:-}" > "$dir/Contents/Info.plist"
	codesign --force --sign - "$dir"
	echo "macos: $dir"
	bundle_log "$dir"
	bundle_check "$app"
}

# What a reader needs of a bundle, in the log (the bundle itself is not an artifact): its
# files (bytes, sha256), Info.plist and the signature.
bundle_log() { # dir
	local f files
	files=$(cd "$1" && find . -type f | sed 's|^\./||' | sort) && [ -n "$files" ] || { echo "macos: FAIL bundle: no file list of $1"; return 1; }
	echo "macos: files of $(basename "$1") (bytes, sha256):"
	while read -r f; do
		echo "  $f $(wc -c < "$1/$f" | tr -d ' ') $(shasum -a 256 < "$1/$f" | cut -d' ' -f1)"
	done <<< "$files"
	echo "macos: Info.plist of $(basename "$1"):"
	sed 's/^/  /' "$1/Contents/Info.plist"
	echo "macos: codesign -dv of $(basename "$1"):"
	codesign -dv "$1" 2>&1 | sed 's/^/  /'
}

# A file check of the bundle (no launch, no Finder).
# An app that uses core GpuDevice holds the mark of `GpuDevice.open!` (as apk.sh and boink's site).
uses_gpu() { grep -aq 'boink:core.GpuDevice.open!' "$1"; }

# The GPU library of `zig build -Dgpu macos-gpu`, signed, into DIR.
gpu_libs() { # dir
	local from=${GPU_DIR:-zig-out/macos-gpu} f
	mkdir -p "$1"
	for f in libboink_gpu.dylib libwgpu_native.dylib; do
		[ -f "$from/$f" ] || { echo "macos: no $from/$f (zig build -Dgpu macos-gpu, or GPU_DIR)" >&2; return 1; }
		cp "$from/$f" "$1/"
		codesign --force --sign - "$1/$f"
	done
}

# GPU15: the GPU kinds on Metal, headless. A runner with no Metal device passes and says so.
metal_device() {
	printf 'import Metal\nprint(MTLCreateSystemDefaultDevice()?.name ?? "")\n' > "$OUT/metal-device.swift"
	swift "$OUT/metal-device.swift" || { echo "macos: FAIL $1: the Metal device probe did not run" >&2; return 1; }
}

gpu() {
	local dev exe=$ROOT/$OUT/gpu code=0 app=$ROOT/$OUT/gpu-bundle
	dev=$(metal_device gpu) || return 1
	if [ -z "$dev" ]; then
		echo "macos: gpu: Metal device: none"
		echo "macos: gpu: SKIP, this runner has no Metal device"
		return 0
	fi
	echo "macos: gpu: Metal device: $dev"
	build gpu
	uses_gpu "$exe" || { echo "macos: FAIL gpu: $exe has no mark of GpuDevice.open!"; return 1; }
	build frame
	build present
	build over
	# No library in the app: status 3, shown as the app's error. After both builds: each `boink build`
	# puts the libraries beside its program.
	rm -f "$OUT"/libboink_gpu.dylib "$OUT"/libwgpu_native.dylib
	gpu_run nolib "$exe" tests/macos/gpu-nolib
	gpu_run frame-nolib "$ROOT/$OUT/frame" tests/macos/frame-nolib
	# Beside the program.
	gpu_libs "$ROOT/$OUT"
	gpu_run beside "$exe" tests/macos/gpu
	# F6: the frame loop of `main.game` on Metal, driven by `frame` steps.
	gpu_run frame "$ROOT/$OUT/frame" tests/macos/frame
	# The picture of a frame loop reaches the real layer of its element. The capture of the window is
	# reported: a runner can have no display.
	rm -f "$OUT/present.png"
	BOINK_CAPTURE=$ROOT/$OUT/present.png gpu_run present "$ROOT/$OUT/present" tests/macos/present
	echo "macos: gpu: present (reported): $(grep '^capture ' "$OUT/gpu-present.err" || echo 'no capture'), $(grep '^drawables ' "$OUT/gpu-present.err" | tail -1)"
	# Controls over the surface: which presses the game gets.
	rm -f "$OUT/over.png"
	BOINK_CAPTURE=$ROOT/$OUT/over.png gpu_run over "$ROOT/$OUT/over" tests/macos/over
	# The real display link of `frame` in the step mode's window. Reported, not gated.
	printf 'start\ngpu-surface pic 64 32\nframe-link\n' > "$OUT/frame-link.steps"
	BOINK_EXE=$ROOT/$OUT/frame STEPS_LIMIT=60 run_steps gpu "$ROOT/$OUT/frame-link.steps" "$OUT/frame-link.out" || code=$?
	echo "macos: gpu: frame-link (reported): exit $code, $(grep -o 'frame-link: [^"]*' "$OUT/frame-link.out" || echo 'no line')"
	show_err "$OUT/frame-link.err" "frame link"
	code=0
	rm -f "$OUT"/libboink_gpu.dylib "$OUT"/libwgpu_native.dylib
	# In Contents/Frameworks, as in a bundle.
	rm -rf "${app:?}"
	mkdir -p "$app/Contents/MacOS"
	cp "$exe" "$app/Contents/MacOS/gpu"
	gpu_libs "$app/Contents/Frameworks"
	gpu_run frameworks "$app/Contents/MacOS/gpu" tests/macos/gpu
	# A real surface: the element's CAMetalLayer in the step mode's window. Reported, not gated.
	printf 'start\nclick button "surface"\nawait-work\ndump\n' > "$OUT/gpu-surface.steps"
	BOINK_EXE=$app/Contents/MacOS/gpu STEPS_LIMIT=60 run_steps gpu "$ROOT/$OUT/gpu-surface.steps" "$OUT/gpu-surface.out" || code=$?
	echo "macos: gpu: surface (reported): exit $code, $(grep -o 'one surface;[^"|]*framed\|two surfaces;[^"|]*' "$OUT/gpu-surface.out" || echo 'no framed line')"
	show_err "$OUT/gpu-surface.err" "gpu surface"
	# The offscreen surface by `gpu-surface` steps. The element's real one goes first: with it, a surface with
	# no layer means that the system took the window. Reported, not gated.
	awk '{ print } /^start$/ { print "gpu-surface pic gone" }' tests/macos/gpu-sink.steps > "$OUT/gpu-sink.steps"
	code=0
	BOINK_EXE=$app/Contents/MacOS/gpu STEPS_LIMIT=60 run_steps gpu "$ROOT/$OUT/gpu-sink.steps" "$OUT/gpu-sink.out" || code=$?
	local same=differs
	sed '/^> gpu-surface pic gone$/{N;d;}' "$OUT/gpu-sink.out" > "$OUT/gpu-sink.seen"
	sed '/^> gpu-surface pic gone$/{N;d;}' tests/macos/gpu-sink.out | diff -u - "$OUT/gpu-sink.seen" > "$OUT/gpu-sink.diff" && same=equals
	echo "macos: gpu: gpu-sink (reported): exit $code, the transcript $same tests/macos/gpu-sink.out"
	sed -n '1,60s/^/  /p' "$OUT/gpu-sink.diff"
	show_err "$OUT/gpu-sink.err" "gpu sink"
	echo "macos: gpu: pass"
}

# `gpu` with stubs for what needs a Mac, so its order of builds and library copies runs anywhere.
# `build` puts the libraries beside the program, as `boink build` does; each step list answers its golden.
gpu_stubbed() (
	OUT=$OUT/gpu-check
	rm -rf "$OUT"
	mkdir -p "$OUT"
	swift() { echo stub; }
	gpu_libs() { mkdir -p "$1"; : > "$1/libboink_gpu.dylib"; : > "$1/libwgpu_native.dylib"; }
	build() { : > "$OUT/$1"; gpu_libs "$OUT"; }
	uses_gpu() { :; }
	run_steps() { cp "${2%.steps}.out" "$3" 2> /dev/null || : > "$3"; }
	gpu
)

gpu_check() {
	local log body mutant
	log=$(gpu_stubbed 2>&1 || true)
	case $log in
	*"macos: FAIL"*) echo "$log"; echo "macos: FAIL gpu-check"; return 1 ;;
	*"macos: gpu: pass"*) ;;
	*) echo "$log"; echo "macos: FAIL gpu-check: gpu did not reach its end"; return 1 ;;
	esac
	# The built-in mutant: `build frame` after the libraries are removed.
	body=$(declare -f gpu)
	mutant=${body/gpu_run frame-nolib/build frame; gpu_run frame-nolib}
	[ "$mutant" != "$body" ] || { echo "macos: FAIL gpu-check: its mutant changes nothing"; return 1; }
	log=$(eval "$mutant"; gpu_stubbed 2>&1 || true)
	case $log in
	*"macos: FAIL gpu frame-nolib: libboink_gpu.dylib"*) ;;
	*) echo "$log"; echo "macos: FAIL gpu-check: its mutant passed"; return 1 ;;
	esac
	echo "macos: gpu-check: pass (each case of gpu runs with or without the libraries as its name says)"
}

# STEPS.steps on EXE, its transcript against STEPS.out (the Linux test host's golden).
gpu_run() { # what exe steps
	local what=$1 code=0 out=$OUT/gpu-$1.out has=no want=no
	[ ! -e "$(dirname "$2")/libboink_gpu.dylib" ] || has=yes
	case $what in beside | frame | present | over) want=yes ;; esac
	[ "$has" = "$want" ] || { echo "macos: FAIL gpu $what: libboink_gpu.dylib beside the program: $has, want $want"; return 1; }
	BOINK_EXE=$2 run_steps gpu "$ROOT/$3.steps" "$out" || code=$?
	show_err "$OUT/gpu-$what.err" "gpu $what"
	diff -u "$3.out" "$out" || { echo "macos: FAIL gpu $what: the transcript differs from $3.out"; return 1; }
	[ "$code" -eq 0 ] || { echo "macos: FAIL gpu $what: exit $code"; return 1; }
	echo "macos: gpu: $what: pass (the transcript equals $3.out)"
}

# An app that uses core Asset, Audio, Saves or TextRaster holds a mark of each (as zig/boink/src/media.zig).
uses_media() { grep -aqE 'boink:core\.((Asset|Audio)\.open!\.media|Saves\.libmedia|TextRaster\.media)' "$1"; }
opens_assets() { grep -aqF 'boink:core.Asset.open!.media' "$1"; }
opens_audio() { grep -aqF 'boink:core.Audio.open!.media' "$1"; }

# The games of the rocconstein checkout ENGINE as apps of the Mac, each with the files of
# tests/macos/games/NAME over a copy of its folder. They draw on the real layer of their element, play on
# the real sound device, and their windows are captured (games/NAME-LABEL.png). The frame times are a report.
games() { # engine name...
	local eng g dev bad=""
	eng=$(cd "$1" && pwd)
	shift
	mkdir -p "$OUT/games"
	dev=$(metal_device games) || return 1
	if [ -z "$dev" ]; then
		echo "macos: games: SKIP, this runner has no Metal device"
		return 0
	fi
	echo "macos: games: Metal device: $dev"
	[ -e "$PF/targets/macos-sysroot" ] || sysroot
	ROC_BOINK_DIR=$ROOT "$eng/scripts/fetch-roc-boink.sh"
	# A game that fails does not stop the next one.
	[ "${GAMES_STEPS:-1}" = 0 ] || for g in "$@"; do
		{ game_build "$eng" "$g" "$g" && game_run "$g" "$g"; } || bad="$bad $g"
		[ ! -f "tests/macos/games/$g-again.steps" ] || game_again "$g" || bad="$bad $g-again"
	done
	# As a player has it: the release host in an app that `open` starts.
	echo "macos: games: $(date -u +%H:%M:%S) the release host"
	host release > "$OUT/games/host-release.log" 2>&1 || { tail -30 "$OUT/games/host-release.log"; echo "macos: FAIL games: the release host"; return 1; }
	echo "macos: games: $(date -u +%H:%M:%S) the release host is built"
	swiftc -O tests/macos/games/look.swift -o "$OUT/games/look" || return 1
	for g in "$@"; do
		{ game_build "$eng" "$g" "$g-release" && game_open "$g"; } || bad="$bad $g-app"
	done
	[ -z "$bad" ] || { echo "macos: FAIL games:$bad"; return 1; }
	echo "macos: games: pass"
}

# examples/GAME with the files of tests/macos/games/GAME, built on the host of targets/arm64mac into games/TO.
game_build() { # engine game to
	local dir=$1/examples/$2-mac to=$OUT/games/$3 exe=$ROOT/$OUT/games/$3/$2 watch f
	rm -rf "${dir:?}" "${to:?}"
	# The page of the example for phones has elements that the Mac does not have.
	cp -R "$1/examples/$2" "$dir" && rm -f "$dir"/*.boink && cp tests/macos/games/"$2"/* "$dir/" && mkdir -p "$to" || return 1
	# Without the cache, because the compiler can hang in the second build of a game. The stacks tell where.
	(sleep 420 && sample roc 3 -file "$ROOT/$OUT/games/$3.roc.txt") > /dev/null 2>&1 &
	watch=$!
	(cd "$dir" && ROC=$ROC perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 480 "$ROOT/zig-out/bin/boink" build --no-cache -j1 --opt=speed --output="$exe" app.roc) || {
		echo "macos: FAIL games $3: boink build"
		# On a runner, a compiler left behind would hold the log open, and the job would not end.
		[ -z "${CI:-}" ] || pgrep -x roc | xargs kill -9 2> /dev/null || true
		return 1
	}
	kill "$watch" 2> /dev/null || true
	[ -d "$to/assets" ] || { echo "macos: FAIL games $3: boink build put no assets beside the program"; return 1; }
	for f in media packs audio opus; do
		[ -f "$to/libboink_$f.dylib" ] || { echo "macos: FAIL games $3: boink build put no libboink_$f.dylib beside the program"; return 1; }
		codesign --verify --strict "$to/libboink_$f.dylib" || { echo "macos: FAIL games $3: the signature of libboink_$f.dylib, as boink build ships it"; return 1; }
	done
	echo "macos: games: $3: boink build ships libboink_media, _packs, _audio and _opus, each with a valid signature"
	gpu_libs "$to" || return 1
	echo "macos: games: $3: $(file -b "$exe"), $(du -k "$exe" | cut -f1) KB, $(du -sk "$to/assets" | cut -f1) KB of assets"
}

# The app of the release build, started by `open`: it shows a picture that moves, stands still under a window
# of another app, and shows a moving picture again when that window goes.
game_open() { # game
	local g=$1 name=Game-$1 from=$OUT/games/$1-release app=$ROOT/$OUT/games/Game-$1.app shots=$OUT/games/$1-app look=$OUT/games/look i pid seen code=0
	rm -rf "${app:?}"
	mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
	cp "$from/$g" "$app/Contents/MacOS/$name" && cp -R "$from/assets" "$app/Contents/Resources/assets" && cp "$from"/*.dylib "$app/Contents/Frameworks/" || return 1
	info_plist "$name" > "$app/Contents/Info.plist"
	codesign --force --sign - "$app" || return 1
	echo "macos: games: $(date -u +%H:%M:%S) open $name"
	open "$app" || { echo "macos: FAIL games $g-app: open"; return 1; }
	for i in 1 2 3 4 5 6; do
		sleep 1
		echo "macos: games: $g-app: second $i: $("$look" state "$name")"
	done
	pid=$(pgrep -x "$name") || { echo "macos: FAIL games $g-app: it does not run"; log show --last 1m --style compact --predicate "process == \"$name\"" 2> /dev/null | tail -20; return 1; }
	game_shots "$name" "$shots-open" && seen=$(game_seen "$shots-open") || code=1
	echo "macos: games: $g-app: open: ${seen:-no capture}; memory $(ps -o rss= -p "$pid") KB"
	for i in media packs audio opus; do
		lsof -p "$pid" 2> /dev/null | grep "Frameworks/libboink_$i.dylib" > /dev/null || { echo "macos: FAIL games $g-app: it has not loaded libboink_$i.dylib"; code=1; }
	done
	# Reported: the system tells which programs hold a sound device. A hidden app gives it back.
	echo "macos: games: $g-app: sound: open: $(sound_of "$pid"), hidden: $(app_hidden "$name" true && sound_of "$pid"), shown: $(app_hidden "$name" false && sound_of "$pid")"
	"$look" cover 8 &
	sleep 4
	echo "macos: games: $g-app: covered: $("$look" state "$name")"
	screencapture -x "$shots-cover-screen.png"
	game_shots "$name" "$shots-covered" || true
	echo "macos: games: $g-app: covered: $(game_seen "$shots-covered")"
	wait $!
	game_shots "$name" "$shots-back" && seen=$(game_seen "$shots-back") || { code=1; seen=; }
	echo "macos: games: $g-app: back: ${seen:-no capture}; $("$look" state "$name"); memory $(ps -o rss= -p "$pid") KB"
	screencapture -x "$shots-back-screen.png"
	game_end "$name" "$pid" cmd-q "$shots" || code=1
	open "$app" && sleep 4 && pid=$(pgrep -x "$name") && game_end "$name" "$pid" close "$shots" || { echo "macos: FAIL games $g-app: the close of the last window"; code=1; }
	for i in open back; do
		game_seen "$shots-$i" | grep -q 'a picture that moves' || { echo "macos: FAIL games $g-app: $i: no picture that moves"; code=1; }
	done
	[ $code -ne 0 ] || echo "macos: games: $g-app: pass (opened, covered and back, with a picture that moves)"
	return $code
}

# Ends the app as a person does: `cmd-q`, or `close`, the button of its last window. It must be gone after 10 s.
game_end() { # app-name pid how to
	local name=$1 pid=$2 how=$3 out=$4-$3 i did
	case $how in
	cmd-q) did='keystroke "q" using command down' ;;
	close) did='click (first button of window 1 whose subrole is "AXCloseButton")' ;;
	esac
	perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 10 osascript \
		-e "tell application \"System Events\" to tell process \"$name\" to set frontmost to true" -e 'delay 0.3' \
		-e "tell application \"System Events\" to tell process \"$name\" to $did" > "$out.txt" 2>&1 || echo "macos: games: $name: $how: osascript: $(head -2 "$out.txt" | tr '\n' ' ')"
	for i in 1 2 3 4 5 6 7 8 9 10; do
		kill -0 "$pid" 2> /dev/null || { echo "macos: games: $name: $how: gone after $i s"; return 0; }
		sleep 1
	done
	echo "macos: FAIL games $name: $how: it still runs after 10 s; its stacks:"
	sample "$pid" 3 -file "$out.sample.txt" > /dev/null 2>&1 || true
	head -150 "$out.sample.txt" || true
	kill -9 "$pid"
	return 1
}

# Hides or shows an app as Cmd+H and a click in the Dock do.
app_hidden() { # app-name true|false
	local visible=true
	[ "$2" = false ] || visible=false
	perl -e 'alarm shift; exec @ARGV or die "exec: $!"' 10 osascript -e "tell application \"System Events\" to set visible of process \"$1\" to $visible" > /dev/null 2>&1
	sleep 3
}

# Core Audio keeps the machine awake for a program whose device runs.
sound_of() { # pid
	if pmset -g assertions 2> /dev/null | grep -A3 coreaudiod | grep "PID: *$1\." > /dev/null; then echo runs; else echo "does not run"; fi
}

# Two captures of the window, about a second apart.
game_shots() { # app-name to
	local wid
	rm -f "$2-1.png" "$2-2.png"
	wid=$("$OUT/games/look" window "$1")
	[ -n "$wid" ] || { echo "macos: games: $1 has no window on the screen"; return 1; }
	screencapture -x -o -l "$wid" "$2-1.png" && sleep 1 && screencapture -x -o -l "$wid" "$2-2.png"
}

# What two captures show. A window with no game has a colour or two in its middle.
game_seen() { # to
	local colours differ
	read -r colours differ <<< "$("$OUT/games/look" colours "$1-1.png" "$1-2.png")"
	if [ "${colours:-0}" -lt 8 ]; then
		echo "empty (${colours:-0} colours)"
	elif [ "$differ" -lt 0 ]; then
		echo "two pictures that cannot be compared"
	elif [ "$differ" -eq 0 ]; then
		echo "a picture that stands still ($colours colours)"
	else
		echo "a picture that moves ($colours colours, $differ points differ)"
	fi
}

# STEPS.steps on the built game: its transcript without the lines that depend on the speed of the
# machine (the calls of a step, the tasks, the parts of the host) and without the numbers of a saved world.
game_run() { # game steps
	local g=$1 out=$OUT/games/$2.out code=0 watch
	# The stacks of a program that does not end, before its limit.
	(sleep 130 && pgrep -x "$g" > /dev/null && sample "$g" 3 -file "$OUT/games/$2.sample.txt") > /dev/null 2>&1 &
	watch=$!
	BOINK_EXE=$ROOT/$OUT/games/$g/$g BOINK_CAPTURE=$ROOT/$OUT/games/$2 BOINK_MEDIA_REAL=1 STEPS_LIMIT=150 \
		BOINK_SAVES_DIR=$ROOT/$OUT/games/$g/saves TEST_ASSETS=$ROOT/$OUT/games/$g/assets \
		run_steps "$g" "$ROOT/tests/macos/games/$2.steps" "$out" || code=$?
	kill "$watch" 2> /dev/null || true
	[ ! -f "$OUT/games/$2.sample.txt" ] || { echo "macos: games: $2: did not end; its stacks:"; head -150 "$OUT/games/$2.sample.txt"; }
	show_err "${out%.out}.err" "games $2"
	grep -E '^(frame-times|capture|visible:) ' "${out%.out}.err" | sed 's/^/macos: games: /'
	game_text < "$out" | diff -u "tests/macos/games/$2.out" - || { echo "macos: FAIL games $2: the transcript differs from tests/macos/games/$2.out"; return 1; }
	[ "$code" -eq 0 ] || { echo "macos: FAIL games $2: exit $code"; return 1; }
	echo "macos: games: $2: pass (the transcript equals tests/macos/games/$2.out)"
}

game_text() { grep -vE '^(  @|= |host: )' | sed -E 's/(:id "saved" ")loot [^"]*"/\1a world"/'; }

# The world that the second run loaded is the one that the first run saved, in each bit.
game_again() { # game
	local saved loaded
	game_run "$1" "$1-again" || return 1
	saved=$(grep -o ':id "saved" "loot [^"]*"' "$OUT/games/$1.out" | tail -1)
	loaded=$(grep -o ':id "saved" "loot [^"]*"' "$OUT/games/$1-again.out" | tail -1)
	[ -n "$saved" ] && [ "$saved" = "$loaded" ] || { printf 'macos: FAIL games %s: saved  %s\nloaded %s\n' "$1" "$saved" "$loaded"; return 1; }
	echo "macos: games: $1: the world of the save is back after a restart (${#saved} characters of numbers equal)"
}

# The libraries of `zig build macos-media`, signed, into DIR.
media_libs() { media_lib "$1" libboink_media.dylib; }
packs_lib() { media_lib "$1" libboink_packs.dylib; }
audio_lib() { media_lib "$1" libboink_audio.dylib; }
media_lib() { # dir file
	local from=${MEDIA_DIR:-zig-out/media}/aarch64-macos f=$2
	mkdir -p "$1"
	[ -f "$from/$f" ] || { echo "macos: no $from/$f (zig build macos-media, or MEDIA_DIR)" >&2; return 1; }
	cp "$from/$f" "$1/"
	codesign --force --sign - "$1/$f"
}

# Files, sounds, saves, text and devices of a game (core Asset, Audio, Saves, TextRaster, Controls).
media() {
	local exe=$ROOT/$OUT/devices app=$ROOT/$OUT/media-bundle code=0 line
	build devices
	uses_media "$exe" || { echo "macos: FAIL media: $exe has no mark of the media library"; return 1; }
	build counter
	if uses_media "$ROOT/$OUT/counter"; then echo "macos: FAIL media: counter has a mark of the media library"; return 1; fi
	saves_only
	# After the builds: `boink build` may put the libraries beside its program.
	rm -f "$OUT"/libboink_media.dylib "$OUT"/libboink_packs.dylib "$OUT"/libboink_audio.dylib
	media_run nolib "$exe" devices-nolib
	media_libs "$ROOT/$OUT"
	packs_lib "$ROOT/$OUT"
	audio_lib "$ROOT/$OUT"
	media_run beside "$exe" devices
	media_run mac "$exe" devices-mac
	# A real sound device. Reported, not gated: a runner can have none.
	printf 'host-parts\nstart\nclick button "sound"\nawait-work\ndump\n' > "$OUT/media-sound.steps"
	BOINK_MEDIA_REAL=1 media_steps "$exe" "$ROOT/$OUT/media-sound.steps" "$OUT/media-sound.out" || code=$?
	line=$(grep -o 'sound [0-9]* on port [0-9]*' "$OUT/media-sound.out" || echo 'no sound')
	echo "macos: media: real device (reported): exit $code, $line"
	show_err "$OUT/media-sound.err" "media sound"
	rm -f "$OUT"/libboink_media.dylib "$OUT"/libboink_packs.dylib "$OUT"/libboink_audio.dylib
	# In Contents/Frameworks, as in a bundle.
	rm -rf "${app:?}"
	mkdir -p "$app/Contents/MacOS"
	cp "$exe" "$app/Contents/MacOS/devices"
	media_libs "$app/Contents/Frameworks"
	packs_lib "$app/Contents/Frameworks"
	audio_lib "$app/Contents/Frameworks"
	media_run frameworks "$app/Contents/MacOS/devices" devices
	echo "macos: media: pass"
}

# An app that only saves has libboink_media and no other library, and loads no sound of the system because of it.
saves_only() {
	local exe=$ROOT/$OUT/saves_only got want
	build saves_only
	got=$(cd "$OUT" && ls libboink_*.dylib 2> /dev/null | paste -sd' ' -) || true
	[ "$got" = libboink_media.dylib ] || { echo "macos: FAIL media: boink build put '$got' beside an app that only saves, want libboink_media.dylib"; return 1; }
	media_run saves "$exe" saves_only
	got=$(images_of "$exe" saves_only) && want=$(images_of "$ROOT/$OUT/counter" counter) || return 1
	echo "macos: media: saves: an app that only saves loads: $got"
	echo "macos: media: saves: an app with no library loads: $want"
	[ "$got" = "${want:+$want }libboink_media.dylib" ] || { echo "macos: FAIL media: the app that only saves loads more than libboink_media.dylib"; return 1; }
}

# The libraries of sound of the system and of boink that EXE loads in its steps.
images_of() { # exe steps
	local out=$OUT/media-images start=$ROOT/$OUT/media-images.sh
	# The system takes DYLD variables away from env and perl, so they are set after these.
	printf '#!/bin/bash\nDYLD_PRINT_LIBRARIES=1 exec "%s" "$@"\n' "$1" > "$start"
	chmod +x "$start"
	media_steps "$start" "$ROOT/tests/macos/$2.steps" "$out.out" || { echo "macos: FAIL media: the images of $2: the steps fail" >&2; return 1; }
	grep -q AppKit "$out.err" || { echo "macos: FAIL media: the images of $2: no list" >&2; return 1; }
	grep -oE '(AudioToolbox|CoreAudio|libboink_[a-z]+\.dylib)$' "$out.err" | LC_ALL=C sort -u | paste -sd' ' -
}

# EXE on STEPS with the assets of the test app and a new folder for its saves.
media_steps() { # exe steps out
	local saves code=0
	saves=$(mktemp -d)
	BOINK_EXE=$1 BOINK_SAVES_DIR=$saves TEST_ASSETS=$ROOT/tests/macos/devices/assets run_steps devices "$2" "$3" || code=$?
	rm -rf "${saves:?}"
	return $code
}

media_run() { # what exe steps
	local what=$1 code=0 out=$OUT/media-$1.out has=no want=no
	[ ! -e "$(dirname "$2")/libboink_media.dylib" ] || has=yes
	case $what in beside | mac | saves) want=yes ;; esac
	[ "$has" = "$want" ] || { echo "macos: FAIL media $what: libboink_media.dylib beside the program: $has, want $want"; return 1; }
	media_steps "$2" "$ROOT/tests/macos/$3.steps" "$out" || code=$?
	show_err "$OUT/media-$what.err" "media $what"
	diff -u "tests/macos/$3.out" "$out" || { echo "macos: FAIL media $what: the transcript differs from tests/macos/$3.out"; return 1; }
	[ "$code" -eq 0 ] || { echo "macos: FAIL media $what: exit $code"; return 1; }
	echo "macos: media: $what: pass (the transcript equals tests/macos/$3.out)"
}

# `media` with stubs for what needs a Mac, as `gpu_stubbed`.
media_stubbed() (
	OUT=$OUT/media-check
	rm -rf "$OUT"
	mkdir -p "$OUT"
	media_libs() { mkdir -p "$1"; : > "$1/libboink_media.dylib"; }
	packs_lib() { : > "$1/libboink_packs.dylib"; }
	audio_lib() { : > "$1/libboink_audio.dylib"; }
	build() { : > "$OUT/$1"; media_libs "$OUT"; }
	images_of() { [ "$2" = counter ] || echo libboink_media.dylib; }
	uses_media() { [ "$(basename "$1")" = devices ]; }
	run_steps() { cp "${2%.steps}.out" "$3" 2> /dev/null || : > "$3"; }
	media
)

# bundle_media with stubs for the libraries: what the bundle of an app with the mark MARK holds.
bundled() ( # mark
	MEDIA_DIR=$OUT/bundled
	rm -rf "${MEDIA_DIR:?}"
	mkdir -p "$MEDIA_DIR/aarch64-macos"
	echo packs > "$MEDIA_DIR/aarch64-macos/PACKS-LICENSES.md"
	echo audio > "$MEDIA_DIR/aarch64-macos/AUDIO-LICENSES.md"
	media_lib() { mkdir -p "$1" && : > "$1/$2"; }
	printf 'program %s' "$1" > "$MEDIA_DIR/app"
	bundle_media "$MEDIA_DIR/app" "$MEDIA_DIR/A.app" || exit 1
	[ ! -d "$MEDIA_DIR/A.app" ] || find "$MEDIA_DIR/A.app" -type f -exec basename {} \; | LC_ALL=C sort | paste -sd' ' -
)

bundled_check() {
	local mark want got
	while IFS='|' read -r mark want; do
		got=$(bundled "$mark") || return 1
		[ "$got" = "$want" ] || { echo "macos: FAIL media-check: the bundle of an app with '$mark' holds '$got', want '$want'"; return 1; }
	done <<-'CASES'
		|
		boink:core.Saves.libmedia|libboink_media.dylib
		boink:core.TextRaster.media|libboink_media.dylib
		boink:core.Asset.open!.media|boink-packs.md libboink_media.dylib libboink_packs.dylib
		boink:core.Audio.open!.media|boink-audio.md libboink_audio.dylib libboink_media.dylib
		boink:core.Asset.open!.media boink:core.Audio.open!.media|boink-audio.md boink-packs.md libboink_audio.dylib libboink_media.dylib libboink_packs.dylib
	CASES
}

media_check() {
	local log body mutant
	bundled_check || return 1
	log=$(media_stubbed 2>&1 || true)
	case $log in
	*"macos: FAIL"*) echo "$log"; echo "macos: FAIL media-check"; return 1 ;;
	*"macos: media: pass"*) ;;
	*) echo "$log"; echo "macos: FAIL media-check: media did not reach its end"; return 1 ;;
	esac
	# The built-in mutant: the library is put back before the run without it.
	body=$(declare -f media)
	mutant=${body/media_run nolib/build counter; media_run nolib}
	[ "$mutant" != "$body" ] || { echo "macos: FAIL media-check: its mutant changes nothing"; return 1; }
	log=$(eval "$mutant"; media_stubbed 2>&1 || true)
	case $log in
	*"macos: FAIL media nolib: libboink_media.dylib"*) ;;
	*) echo "$log"; echo "macos: FAIL media-check: its mutant passed"; return 1 ;;
	esac
	echo "macos: media-check: pass (each case of media runs with or without the library as its name says, and a bundle has only the libraries that its app uses)"
}

bundle_check() { # app
	local app=$1 name dir src=examples/macos/$1/assets bad=0 f min files
	name=$(bundle_name "$app")
	dir=$ROOT/$OUT/$name.app
	need() { # what command...
		local what=$1
		shift
		if "$@" > /dev/null 2>&1; then echo "  ok   $what"; else echo "  FAIL $what"; bad=1; fi
	}
	[ -d "$dir" ] || { echo "macos: no $dir (scripts/macos.sh bundle $app)" >&2; return 1; }
	echo "macos: bundle-check $name.app"
	need "Contents/MacOS/$name is executable" test -x "$dir/Contents/MacOS/$name"
	need "Info.plist is a valid plist" plutil -lint "$dir/Contents/Info.plist"
	min=$(plutil -extract LSMinimumSystemVersion raw "$dir/Contents/Info.plist" 2> /dev/null)
	echo "macos: bundle-check $name.app: LSMinimumSystemVersion ${min:-missing}"
	need "LSMinimumSystemVersion is 15.0" test "$min" = 15.0
	need "CFBundleExecutable is $name" test "$(plutil -extract CFBundleExecutable raw "$dir/Contents/Info.plist")" = "$name"
	need "CFBundleIconFile is AppIcon" test "$(plutil -extract CFBundleIconFile raw "$dir/Contents/Info.plist")" = AppIcon
	need "Resources/AppIcon.icns is an icns" test "$(head -c 4 "$dir/Contents/Resources/AppIcon.icns")" = icns
	rm -rf "${OUT:?}/check.iconset"
	need "Resources/AppIcon.icns holds the 1024 px icon" sh -c "iconutil -c iconset '$dir/Contents/Resources/AppIcon.icns' -o '$OUT/check.iconset' && test -f '$OUT/check.iconset/icon_512x512@2x.png'"
	files=$(cd "$src" && find . -type f | sed 's|^\./||' | sort) && [ -n "$files" ] || { echo "macos: FAIL bundle-check $name.app: no file list of $src"; return 1; }
	while read -r f; do
		need "Resources/assets/$f is $src/$f" cmp "$src/$f" "$dir/Contents/Resources/assets/$f"
	done <<< "$files"
	need "the ad-hoc signature holds" codesign --verify --strict "$dir"
	[ $bad -eq 0 ] || { echo "macos: FAIL bundle-check $name.app"; return 1; }
	echo "macos: bundle-check $name.app: pass"
}

case ${1:-} in
versions) versions ;;
typecheck) typecheck ;;
host) [ $# -le 2 ] || { echo "usage: scripts/macos.sh host [test]" >&2; exit 2; }; host "${2:-release}" ;;
app) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh app APP" >&2; exit 2; }; app "$2" ;;
live) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh live APP" >&2; exit 2; }; live "$2" ;;
timing) [ $# -eq 3 ] || { echo "usage: scripts/macos.sh timing APP FLAGS" >&2; exit 2; }; timing "$2" "$3" ;;
spec) [ $# -eq 3 ] || { echo "usage: scripts/macos.sh spec APP SPEC" >&2; exit 2; }; spec "$2" "$3" ;;
edit) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh edit APP" >&2; exit 2; }; menu_golden edit "$2" ;;
menus) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh menus APP" >&2; exit 2; }; menu_golden menus "$2" ;;
edit-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh edit-mutant APP" >&2; exit 2; }; edit_mutant "$2" ;;
ax) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh ax APP" >&2; exit 2; }; ax "$2" ;;
ax-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh ax-mutant APP" >&2; exit 2; }; ax_mutant "$2" ;;
shot) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh shot APP" >&2; exit 2; }; shot "$2" ;;
tab) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh tab APP" >&2; exit 2; }; tab "$2" ;;
tab-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh tab-mutant APP" >&2; exit 2; }; tab_mutant "$2" ;;
pin-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh pin-mutant APP" >&2; exit 2; }; pin_mutant "$2" ;;
fade-in-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh fade-in-mutant APP" >&2; exit 2; }; fade_in_mutant "$2" ;;
reduce-motion-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh reduce-motion-mutant APP" >&2; exit 2; }; reduce_motion_mutant "$2" ;;
swap-reduce-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh swap-reduce-mutant APP" >&2; exit 2; }; swap_reduce_mutant "$2" ;;
swap-edge-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh swap-edge-mutant APP" >&2; exit 2; }; swap_edge_mutant "$2" ;;
disclose-layout-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh disclose-layout-mutant APP" >&2; exit 2; }; disclose_layout_mutant "$2" ;;
spring-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh spring-mutant APP" >&2; exit 2; }; spring_mutant "$2" ;;
play-reduce-mutant) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh play-reduce-mutant APP" >&2; exit 2; }; play_reduce_mutant "$2" ;;
keys) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh keys APP" >&2; exit 2; }; keys "$2" ;;
window) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh window APP" >&2; exit 2; }; window "$2" ;;
windows) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh windows APP" >&2; exit 2; }; windows_check "$2" ;;
window-report) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh window-report APP" >&2; exit 2; }; window_report "$2" ;;
checks) [ $# -eq 3 ] && { [ "$2" = gated ] || [ "$2" = report ]; } || { echo "usage: scripts/macos.sh checks gated|report LIST" >&2; exit 2; }; checks "$2" "$3" ;;
bundle) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh bundle APP" >&2; exit 2; }; bundle "$2" ;;
info-plist) [ $# -ge 2 ] && [ $# -le 3 ] || { echo "usage: scripts/macos.sh info-plist NAME [SCHEME]" >&2; exit 2; }; info_plist "$2" "${3:-}" ;;
info-plist-check) info_plist_check ;;
src-check)
	src_check
	# The built-in mutant: the order that gave `build frame` the web app of tests/boink/frame.
	if (APP_DIRS="examples/macos tests/boink tests/macos"; src_check) > /dev/null; then
		echo "macos: FAIL src-check: its mutant (tests/boink first) passed" >&2
		exit 1
	fi
	;;
gpu) [ $# -eq 1 ] || { echo "usage: scripts/macos.sh gpu" >&2; exit 2; }; gpu ;;
gpu-check) gpu_check ;;
media) [ $# -eq 1 ] || { echo "usage: scripts/macos.sh media" >&2; exit 2; }; media ;;
media-check) media_check ;;
games) [ $# -ge 3 ] || { echo "usage: scripts/macos.sh games ENGINE NAME..." >&2; exit 2; }; shift; games "$@" ;;
deeplink) deeplink_test ;;
bundle-check) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh bundle-check APP" >&2; exit 2; }; bundle_check "$2" ;;
sysroot) sysroot ;;
build) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh build APP" >&2; exit 2; }; build "$2" ;;
nm) [ $# -eq 2 ] || { echo "usage: scripts/macos.sh nm EXE" >&2; exit 2; }; nm_check "$2" ;;
*) sed -n '2,/^# Environment/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
