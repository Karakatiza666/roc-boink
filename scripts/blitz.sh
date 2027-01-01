#!/usr/bin/env bash
# The Blitz platform (platforms/blitz, docs/gpu/blitz-design.md): glue, host, tests.
#
#   scripts/blitz.sh glue [--check]     regenerate both glues from platforms/blitz/main.roc
#                                       with the pinned glue scripts (platforms/blitz/glue/,
#                                       from the Roc source at the compiler's commit); --check
#                                       fails when the committed glue is stale (scripts/glue.sh
#                                       blitz; scripts/glue.sh does every platform)
#   scripts/blitz.sh sources            the patched Blitz sources: a checkout of the rev pinned in
#                                       platforms/blitz/host/Cargo.toml with the patch series of
#                                       platforms/blitz/patches/blitz applied, in
#                                       .tmp/blitz/blitz-src (the host's [patch] source); made
#                                       again when the rev or a patch changes. From cargo's git
#                                       database when it has the rev, else from GitHub; also
#                                       anyrender_vello 0.16.0 with platforms/blitz/patches/
#                                       anyrender (M7: one GPU device for all windows) in
#                                       .tmp/blitz/anyrender-src, and accesskit_atspi_common
#                                       0.21.1 with platforms/blitz/patches/accesskit (Q3:
#                                       expanded, sort, active descendant) in
#                                       .tmp/blitz/accesskit-src, and stylo 0.24.0 with
#                                       platforms/blitz/patches/stylo (Q4: accent-color;
#                                       Q8: prefers-reduced-motion, @starting-style; Q8a:
#                                       no transition from animations; Q8b: pseudo-elements'
#                                       @starting-style; Q8d: pseudo-elements' animations
#                                       in their transitions; Q8e: forwards fills kept;
#                                       E2: underlying values without animations) in
#                                       .tmp/blitz/stylo-src, and stylo_atoms 0.24.0 with
#                                       platforms/blitz/patches/stylo_atoms (Q8: the
#                                       prefers-reduced-motion atom) in .tmp/blitz/stylo-src,
#                                       and winit-wayland 0.31.0-beta.4 with platforms/blitz/
#                                       patches/winit_wayland (BL1: no KWin blur) in
#                                       .tmp/blitz/winit-src
#   scripts/blitz.sh host               sources, then cargo build of the host (build.rs builds the Zig engine),
#                                       then platforms/blitz/targets/<this machine's target>/
#                                       (x64glibc, arm64glibc, arm64mac or x64mac): libhost.a
#                                       and, on Linux, the glibc start files for `roc build`;
#                                       on macOS the SDK's .tbd stubs of libobjc and the
#                                       frameworks (xcrun; M7)
#   scripts/blitz.sh host-deps          sources, then every dependency of the host as `host`
#                                       builds them, not the host crate (scripts/cargo-deps.sh):
#                                       the first of two capped jobs of a cold host (CI7)
#   scripts/blitz.sh cross-deps TRIPLE  the same for `cross TRIPLE` (exit 77 without the target)
#   scripts/blitz.sh cross-host TRIPLE  the host's static library alone, cross-built for TRIPLE
#                                       as `cross` builds it (its step 2), into
#                                       .tmp/blitz/cross-target/TRIPLE/PROFILE/libhost.a. With
#                                       CROSS_PROFILE=dist (default release) it and cross-deps
#                                       use the dist profile: the hosts of a release
#                                       (scripts/release-platforms.sh, REL3 R1)
#   scripts/blitz.sh crt-files [TARGET] the C runtime files of TARGET's main.roc inputs alone,
#                                       in platforms/blitz/targets/TARGET (Linux; no cargo
#                                       build): x64glibc (default on x86_64) and arm64glibc the
#                                       glibc start files, x64mingw the MinGW runtime and the
#                                       import libraries; for scripts/package-blitz.sh build crt
#   scripts/blitz.sh test               host, the engine's Zig unit tests, the Rust unit tests of
#                                       the host and the scheduler (boink-sched), `roc build` of the
#                                       M0 apps and their headless scripts against the expected
#                                       output, the compiler-rt check, the M1 suites
#                                       fiberpf and scripted, then the release host's Blitz
#                                       script (ui), the sets and dev mode (sets, dev), then the
#                                       real IO suites (net, real). CI runs it in three parts
#                                       (scripts/ci.sh blitz-test-1: unit fiberpf scripted
#                                       net real; blitz-test-2: ui sets; blitz-test-3: dev).
#                                       The harness suites of M2 to M7, the work queue and
#                                       perf/keys are specs (SP4c: tests/blitz/DIR/NAME.scm,
#                                       zig build spec-blitz), and so are the M1 task scripts
#                                       (SP4e: tests/dvui/sched/NAME.scm on the Blitz and DVUI
#                                       drivers at seeds 0 to 20, tests/blitz/sched/search-real.scm)
#   scripts/blitz.sh unit               the head of test: host, the engine's Zig unit tests, the
#                                       Rust unit tests of the host and the scheduler, the glue
#                                       check, the M0 apps' headless scripts and the
#                                       compiler-rt check
#   scripts/blitz.sh ui [NAME...]       the headless harness scripts of UI (m2/todos, the
#                                       release host's own; the other suites are specs since
#                                       SP4c): the app on a real Blitz document with synthetic
#                                       input, no window (`--boink-ui`, the bundled font),
#                                       against NAME.expected and its goldens; NAME is m2/todos
#                                       or todos; a failing pixel golden leaves the actual image
#                                       in .tmp/blitz/ui/actual/
#   scripts/blitz.sh sets               the read and write sets on the Blitz host: the TodoMVC
#                                       template (examples/blitz/todomvc) with its `ops`
#                                       and a copy without them (`view` lowered), the same DOM after
#                                       each step of tests/blitz/sets/todomvc.txt, fewer hole
#                                       calls with the sets, and the mutant with wrong read
#                                       sets caught by the debug check (the item label mutant
#                                       of the todos toggle, W6, is in spec-blitz); then
#                                       scopes
#   scripts/blitz.sh scopes             WRITES W2 on the plain platform: the L3 label scopes and
#                                       write labels of tests/blitz/sets/scopes.roc against
#                                       the same view without labels (fewer hole calls, also
#                                       for replies and task writes), and its mutant
#   scripts/blitz.sh edits              WRITES W5 (edit reports) on the plain platform:
#                                       tests/blitz/sets/edits.roc with edits.txt (the
#                                       reports applied: fewer hole and keys calls and Roc
#                                       allocations), the same DOM as a copy without
#                                       reports, a report that does not fit falls back, and
#                                       the mutant without say! kind 10 fails (in sets)
#   scripts/blitz.sh allocs             the allocation gate's record (docs/TEMPLATES_DESIGN.md
#                                       12.3): the `allocs NAME` lines of the specs (on the
#                                       spec driver) and of the sets' scripts check the last
#                                       update's Roc allocation calls and bytes against
#                                       tests/blitz/alloc_limits.txt (in spec-blitz, which
#                                       also kills a mutant of todos with one more copy per
#                                       update, and sets); this runs them with ALLOC_RECORD=1
#                                       and prints the measured lines (`alloc-limit KEY CALLS
#                                       BYTES`)
#   scripts/blitz.sh dev [--window]     dev mode levels 1 and 3 (host/src/dev.rs), headless: the
#                                       state round trip, SIGTERM, the quit file, the error overlay
#                                       (tests/blitz/dev/*.txt) and the loop of `boink dev`
#                                       imitated (tests/blitz/dev/run.sh --selftest); the kept
#                                       model (keep-*.txt: todos, a field rename, todos' production
#                                       build, init!'s tasks, TodoMVC with keep) and the loop
#                                       with it (run.sh --selftest-keep, SIGTERM and quit file;
#                                       --selftest-keep-tpl: template TodoMVC through
#                                       `boink dev --host=blitz`);
#                                       markup with no build (level 2, dev-specs);
#                                       --window: the loop in real windows (needs a display),
#                                       then the kept model in a real window (keep_window) and
#                                       level 2 in a real window (specs_window)
#   scripts/blitz.sh spec-host [dist]   the spec host (cargo feature `spec`: the spec driver,
#                                       `--boink-spec`, docs/BOINK_SPECS.md 6.2) in
#                                       platforms/blitz/targets/spec/<rt>/ and spec.roc, the
#                                       platform that links it; prints spec.roc's path. dist:
#                                       the cargo profile of a release's hosts
#                                       (scripts/release-spec.sh), with no plain host build
#   scripts/blitz.sh boink-bin          the boink binary scripts/blitz.sh uses (BOINK, else
#                                       zig-out/bin/boink, else built); prints its path
#   scripts/blitz.sh dev-specs [--window]     dev mode level 2 alone (part of dev): new markup
#                                       from dev-specs swapped with no build (specs_test)
#   scripts/blitz.sh run APP.roc [ARGS...]     build APP and run it in a window
#   scripts/blitz.sh build APP.roc      build APP and print the binary's path; an app in a
#                                       directory with .boink templates is built by boink.
#                                       BOINK_DEV=1: the dev build, as `boink dev` makes it
#                                       (`boink build --dev-keep`: `dev: {}` and `keep` in the
#                                       copy's `App.{ ... }`), into .tmp/blitz/bin/dev/
#   scripts/blitz.sh window [APP.roc]   the window smoke check on this display: APP (default
#                                       examples/blitz/todos_l3/todos.roc) opens, paints, stays idle for
#                                       3 s (CPU and frames reported) and closes itself; a
#                                       screenshot of the window's document. Not part of `test`
#                                       (it needs a display: CI step blitz-window); nothing is
#                                       injected. Without APP, then the theme check (Q6a,
#                                       tests/blitz/theme): todos against a fake desktop portal's
#                                       colour scheme in a private D-Bus session, the link
#                                       check (DF5, LK1, tests/blitz/links: links clicked over
#                                       AT-SPI and followed with Enter, a fake opener; OP3,
#                                       tests/blitz/opener: the window closed while openers run),
#                                       the GPU check (GP1, tests/blitz/gpu: an app with no usable
#                                       GPU ends with one line and exit 1), the animation check
#                                       (Q8): frames stop when a CSS
#                                       animation ends, the frame check (A9): frames run while a
#                                       frame subscription is mounted and stop after its UNSUB,
#                                       and the guard check (A5): the loop wakes at the 10 s
#                                       guard of a leave
#   scripts/blitz.sh gpu                the GPU check alone (part of window)
#   scripts/blitz.sh gpu-surface        `<canvas data-gpu>` (spike S2): tests/blitz/gpu_surface in
#                                       real windows under an Xvfb of its own, pixels read from the
#                                       X server, frame times; no bwrap and no session display
#                                       (exit 77 without Xvfb or lavapipe)
#   scripts/blitz.sh windows            the multi-window check on this display (M6): the windows
#                                       test app with three OS windows (main, preferences,
#                                       bare) opens, paints, idles 1.5 s and closes itself;
#                                       every window's title and size reported and checked;
#                                       the three share one GPU device and vello renderer
#                                       (anyrender patches 0001, 0002), and with
#                                       BOINK_SHARED_GPU=0 make three of each
#   scripts/blitz.sh wayland            counter and todomvc in real windows on Wayland (BL1,
#                                       tests/blitz/wayland); inside scripts/hidden-display.sh --wayland
#   scripts/blitz.sh a11y               the AT-SPI check (M6, tests/blitz/a11y): counter,
#                                       todos, widgets, titles, files, keys, dialog and windows in real windows on this
#                                       display, read and acted on over AT-SPI in a private
#                                       D-Bus session with a private HOME and memory GSettings
#                                       (the user's session and settings are never touched;
#                                       M7: fails when the user's dconf database changed);
#                                       skipped (exit 77) without a display, dbus-run-session
#                                       or python3-gi Atspi. On macOS: counter and windows over
#                                       the Accessibility API (tests/blitz/macos/ax-check.sh)
#   scripts/blitz.sh cross [TARGET...]     M7: the host cross-built from Linux (Zig as C
#                                       compiler and linker) for x86_64-pc-windows-gnullvm,
#                                       aarch64-unknown-linux-gnu, aarch64-apple-darwin and
#                                       x86_64-apple-darwin: the scheduler's unit tests linked,
#                                       libhost.a, the counter linked (macOS: up to the SDK's
#                                       frameworks), the compiler-rt check; exit 77 when no
#                                       target is installed (rustup target add)
#   scripts/blitz.sh windows-bundle     M7: cross x86_64-pc-windows-gnullvm, then the Windows
#                                       test bundle .tmp/blitz/roc-boink-blitz-windows-tests.zip
#                                       (tests/blitz/README-os.md)
#   scripts/blitz.sh fiberpf            the fiber test platform (tests/blitz/fiberpf): stack
#                                       overflow on a fiber, crash isolation, the canary, at
#                                       --opt speed and dev
#   scripts/blitz.sh scripted           task logic under `Io.scripted` with no host
#                                       (tests/blitz/scripted, the DVUI suite's programs)
#   scripts/blitz.sh real               the real IO suite (milestone M4, tests/blitz/real/run.sh):
#                                       the CLI ports (tests/blitz/real/apps: stdio, lines, tool,
#                                       fsprobe, wsprobe) with --boink-run and the task scripts of
#                                       the sched apps with `real` against the local servers of
#                                       tests/dvui/net/servers.py (HTTP, HTTPS, ws, wss)
#   scripts/blitz.sh net                the wire tests of the HTTP and WebSocket clients (cargo
#                                       test of hostio::net_tests, tests/blitz/net/run.sh)
#                                       against the same local servers
#   scripts/blitz.sh crt APP.roc...     the compiler-rt check (after test or bless built the
#                                       apps): no symbol strong in two of the Roc app and
#                                       builtins, the Zig engine and Rust
#   scripts/blitz.sh perf               the performance pass's benchmarks (docs/gpu/PERF-PASS.md,
#                                       D1 and D2): host, then tests/blitz/perf/run.sh (resolve
#                                       times per update of lists, documents and tables built from
#                                       ops, 1k to 50k nodes) and tests/blitz/perf/biglist.sh
#                                       (`bench wheel` on examples/biglist_l3, culled and not). Times
#                                       only, no pass or fail; not part of `test` (its counter
#                                       tests are: the host's unit tests, perf.rs)
#   scripts/blitz.sh bless              run the M0 and Blitz scripts and write the expected outputs
#                                       and the rect and pixel goldens (BOINK_BLESS=1); the specs'
#                                       goldens: BOINK_BLESS=1 zig build spec-blitz
#
#   scripts/blitz.sh jobs-tests [T]     the job pool and guard tests (tests/blitz/jobs/run.sh): built
#                                       and run here, or cross-built for target T
#                                       (x86_64-pc-windows-gnullvm: the x64mingw job of blitz-targets)
#   scripts/blitz.sh jobs-mutants       the mutants of jobs.rs and jobs/fork.rs (tests/blitz/jobs/mutants.py)
# Environment: ROC (default tools/roc/roc), CARGO (default cargo on PATH, else
# ~/.cargo/bin/cargo), CARGO_TARGET_DIR (default .tmp/blitz/target), TMPDIR (.tmp/tmp).
# Runs under bash 3.2 and BSD tools (macOS) as under Linux (M7); Windows runs bundles
# made here (windows-bundle). window, windows, dev --window and wayland end with the windowing
# system of each window they opened ("blitz: windows opened: 18 on wayland", from the host's
# `opened` lines); with BLITZ_WINDOW_SYSTEM=x11 or wayland (scripts/ci.sh's window steps) a window
# on another one, or none at all, fails them (WL1). They run on X11 or on Wayland, as the display
# is; on Wayland, windows also checks the titles the compositor got, and window says which two
# checks cannot run there ("limit on Wayland"). Environment for timing: BOINK_LOG_TIMING=1 logs each window's
# creation, renderer and first frame; BOINK_SHARED_GPU=0 gives each window its own device.
# Heavy steps are meant to run inside a memory-capped scope (scripts/ci.sh steps
# blitz-test-1 and blitz-test-2 do that, each part of test under its own 600 s cap):
#   systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 scripts/blitz.sh test
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
mkdir -p "$ROOT/.tmp/tmp" "$ROOT/.tmp/blitz"
export TMPDIR=$ROOT/.tmp/tmp
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/blitz/target}
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
export PATH=$(dirname "$CARGO"):$PATH
PF=platforms/blitz
OUT=$ROOT/.tmp/blitz
# Milestone M7: this machine's OS and the Roc target its host builds for (Linux x64 and
# AArch64, macOS arm64 and x64). Under bash 3.2 (macOS) and GNU or BSD tools; Windows
# runs the binaries cross-built here (tests/blitz/README-os.md, tests/blitz/windows/).
OS=$(uname -s)
case "$OS-$(uname -m)" in
Linux-x86_64) NATIVE=x86_64-unknown-linux-gnu RT=x64glibc ;;
Linux-aarch64) NATIVE=aarch64-unknown-linux-gnu RT=arm64glibc ;;
Darwin-arm64) NATIVE=aarch64-apple-darwin RT=arm64mac ;;
Darwin-x86_64) NATIVE=x86_64-apple-darwin RT=x64mac ;;
*) NATIVE= RT= ;;
esac
TARGET=$PF/targets/${RT:-x64glibc}
if command -v sha256sum > /dev/null; then SHA256=sha256sum; else SHA256="shasum -a 256"; fi
# macOS has no `timeout`: a shim on PATH (for the test scripts too) with perl's alarm
# (whole seconds; exit 142 on expiry, not 124).
if ! command -v timeout > /dev/null; then
	mkdir -p "$OUT/shim"
	printf '%s\n' '#!/bin/sh' 't=${1%s}; shift' 'exec perl -e '"'"'alarm shift; exec @ARGV or die "exec: $!"'"'"' "$t" "$@"' > "$OUT/shim/timeout"
	chmod +x "$OUT/shim/timeout"
	export PATH=$OUT/shim:$PATH
fi
# The newest file named $2 under $1 (find -printf is GNU-only).
newest() { python3 -I -c 'import os,sys
best = max((os.path.getmtime(os.path.join(d, f)), os.path.join(d, f)) for d, _, fs in os.walk(sys.argv[1]) for f in fs if f == sys.argv[2])
print(best[1])' "$1" "$2"; }
# The M0 apps and their scripts: app source, script, expected output.
APPS=(
	"examples/blitz/counter_l3/counter.roc tests/blitz/m0/counter.txt tests/blitz/m0/counter.expected"
	"tests/blitz/m0/lists.roc tests/blitz/m0/lists.txt tests/blitz/m0/lists.expected"
	"tests/blitz/queue/leave.roc tests/blitz/m0/leave.txt tests/blitz/m0/leave.expected"
	"tests/blitz/m0/misplaced.roc tests/blitz/m0/misplaced.txt tests/blitz/m0/misplaced.expected"
)

# The Blitz scripts (the headless harness, `--boink-ui`): DIR/NAME and the app source; the
# script is tests/blitz/DIR/NAME.txt, its output DIR/NAME.expected, its rect and pixel
# goldens in tests/blitz/DIR/goldens/. The harness suites of M2 to M7, the desktop work
# queue and perf/keys are specs since SP4c (tests/blitz/DIR/NAME.scm, docs/BOINK_SPECS.md
# 6.9) on the Blitz spec driver (zig build spec-blitz; spec-blitz-mutants kills the allocation
# limits' and the item label check's mutants of examples/blitz/todos_l3/todos.roc); the scripts both
# hosts ran (tests/parity) since SP4a. Left here: m2/todos, the harness script of the release
# host itself (scripts/package-blitz.sh's release smoke and the Windows bundle run it on a
# host without the cargo feature `spec`).
UI=(
	"m2/todos examples/blitz/todos_l3/todos.roc"
)

# The path of a Blitz script NAME without its extension (.txt, .expected).
script_of() {
	echo "tests/blitz/$1"
}


# The Blitz glue (Zig and Rust) through scripts/glue.sh, the one entry point of every
# platform's glue.
glue() {
	ROC="$ROC" scripts/glue.sh "$@" blitz
}

# The patched Blitz sources (platforms/blitz/patches/blitz/README.md).
BLITZ_URL=https://github.com/DioxusLabs/blitz
BLITZ_PATCHES=$PF/patches/blitz
BLITZ_SRC=$OUT/blitz-src
sources() {
	anyrender || return 1
	accesskit || return 1
	stylo || return 1
	stylo_atoms || return 1
	winit_wayland || return 1
	local rev want db
	rev=$(sed -n 's/^blitz-dom = { git = "[^"]*", rev = "\([0-9a-f]*\)".*/\1/p' "$PF/host/Cargo.toml")
	[ -n "$rev" ] || { echo "blitz: no Blitz rev in $PF/host/Cargo.toml"; return 1; }
	want="$rev $(cd "$BLITZ_PATCHES" && cat series $(cat series) | $SHA256 | cut -c1-16)"
	if [ -f "$BLITZ_SRC/.boink-stamp" ] && [ "$(cat "$BLITZ_SRC/.boink-stamp")" = "$want" ]; then return 0; fi
	if [ ! -d "$BLITZ_SRC/.git" ]; then
		rm -rf "$BLITZ_SRC"
		db=$(ls -d "${CARGO_HOME:-$HOME/.cargo}"/git/db/blitz-* 2> /dev/null | head -1 || true)
		if [ -n "$db" ] && git -C "$db" cat-file -e "$rev^{commit}" 2> /dev/null; then
			git clone -q --shared "$db" "$BLITZ_SRC" 2> /dev/null
		else
			git clone -q "$BLITZ_URL" "$BLITZ_SRC"
		fi
	fi
	git -C "$BLITZ_SRC" cat-file -e "$rev^{commit}" 2> /dev/null || git -C "$BLITZ_SRC" fetch -q "$BLITZ_URL" "$rev"
	git -C "$BLITZ_SRC" checkout -q --detach --force "$rev"
	git -C "$BLITZ_SRC" clean -q -fdx
	local p
	for p in $(cat "$BLITZ_PATCHES/series"); do
		git -C "$BLITZ_SRC" apply --index "$ROOT/$BLITZ_PATCHES/$p" || { echo "blitz: $p does not apply to Blitz $rev"; return 1; }
		git -C "$BLITZ_SRC" -c user.name=boink -c user.email=boink@localhost commit -q -m "$p"
	done
	echo "$want" > "$BLITZ_SRC/.boink-stamp"
	echo "blitz: Blitz $rev with $(wc -l < "$BLITZ_PATCHES/series") patches in $BLITZ_SRC"
}

# A crates.io crate built with a carried patch series (the host's [patch.crates-io]): the
# crate named in PATCHES/source (`name version sha256`; cargo's cache, else
# static.crates.io; SHA-256 checked) unpacked in DIR/NAME with PATCHES/series applied;
# made again when the version or a patch changes. Milestone M7: anyrender_vello
# (platforms/blitz/patches/anyrender/README.md: one GPU device for all windows); desktop
# work queue Q3: accesskit_atspi_common (platforms/blitz/patches/accesskit/README.md:
# expanded, sort and active descendant on AT-SPI); Q4: stylo
# (platforms/blitz/patches/stylo/README.md: `accent-color` for Servo); Q8: stylo_atoms
# (platforms/blitz/patches/stylo_atoms/README.md: the `prefers-reduced-motion` atom); BL1:
# winit-wayland (platforms/blitz/patches/winit_wayland/README.md: no KWin blur).
patched_crate() { # PATCHES DIR
	local patches=$1 dir=$2 name ver sum want crate p src dl=$2/download
	read -r name ver sum < "$patches/source"
	src=$dir/$name
	want="$name $ver $(cd "$patches" && cat series $(cat series) | $SHA256 | cut -c1-16)"
	if [ -f "$src/.boink-stamp" ] && [ "$(cat "$src/.boink-stamp")" = "$want" ]; then return 0; fi
	crate=$(ls "${CARGO_HOME:-$HOME/.cargo}"/registry/cache/*/"$name-$ver.crate" 2> /dev/null | head -1 || true)
	if [ -z "$crate" ]; then
		mkdir -p "$dl"
		crate=$dl/$name-$ver.crate
		curl -sSfL -o "$crate" "https://static.crates.io/crates/$name/$name-$ver.crate" || { echo "blitz: cannot download $name $ver"; return 1; }
	fi
	[ "$($SHA256 < "$crate" | cut -c1-64)" = "$sum" ] || { echo "blitz: $crate does not have the SHA-256 in $patches/source"; return 1; }
	rm -rf "$src" "$dir/$name-$ver"
	mkdir -p "$dir"
	tar -xzf "$crate" -C "$dir"
	mv "$dir/$name-$ver" "$src"
	# The crate's files keep their packing times, older than the last build: cargo would
	# take a source made again with fewer patches for unchanged. Now is newer than any build.
	find "$src" -type f -exec touch {} +
	# A repository of its own: `git apply` inside this checkout's tree would skip the files.
	git -C "$src" init -q
	for p in $(cat "$patches/series"); do
		git -C "$src" apply "$ROOT/$patches/$p" || { echo "blitz: $p does not apply to $name $ver"; return 1; }
	done
	echo "$want" > "$src/.boink-stamp"
	echo "blitz: $name $ver with $(wc -l < "$patches/series") patches in $src"
}
anyrender() {
	patched_crate "$PF/patches/anyrender" "$OUT/anyrender-src"
}
accesskit() {
	patched_crate "$PF/patches/accesskit" "$OUT/accesskit-src"
}
stylo() {
	patched_crate "$PF/patches/stylo" "$OUT/stylo-src"
}
stylo_atoms() {
	patched_crate "$PF/patches/stylo_atoms" "$OUT/stylo-src"
}
winit_wayland() {
	patched_crate "$PF/patches/winit_wayland" "$OUT/winit-src"
}

# The C runtime an app links with (milestone M6, hermetic): Zig's start file and glibc
# $GLIBC stub libraries (the symbols and versions of that glibc, no code; the executable
# uses the system's glibc at run time, any x86_64 glibc >= $GLIBC) and LLVM's libunwind
# (Rust's std calls the unwinder for backtraces even with panic=abort), found in Zig's
# verbose link line of an empty PIE program. Nothing comes from the build machine's C
# library. Made once per Zig and GLIBC (a stamp in $TARGET).
GLIBC=2.31
CRT_FILES="Scrt1.o libunwind.a libc_nonshared.a libm.so.6 libpthread.so.0 libdl.so.2 librt.so.1 libld.so.2 libc.so.6"
crt_files() { # dir [zig arch: x86_64 (default) or aarch64]
	local dir=$1 arch=${2:-x86_64} work=$OUT/crt line f p stamp
	stamp="zig $(tools/zig/zig version) glibc $GLIBC $arch"
	[ "$arch" = x86_64 ] && stamp="zig $(tools/zig/zig version) glibc $GLIBC"
	if [ -f "$dir/.crt-stamp" ] && [ "$(cat "$dir/.crt-stamp")" = "$stamp" ]; then return 0; fi
	rm -rf "$work"
	mkdir -p "$work" "$dir"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	line=$(cd "$work" && "$ROOT/tools/zig/zig" cc -target "$arch-linux-gnu.$GLIBC" -fPIE -pie t.c -o t -lm -lpthread -ldl -lrt -lunwind --verbose 2>&1 | tr ' ' '\n')
	for f in $CRT_FILES; do
		p=$(printf '%s\n' "$line" | grep "/$f\$" | head -1)
		[ -n "$p" ] && [ -f "$p" ] || { echo "blitz: $f is not in zig's link line" >&2; return 1; }
		cp "$p" "$dir/$f"
		chmod u+w "$dir/$f"
	done
	# Zig builds the archives and the start file with debug info (and the build machine's paths).
	if [ "$arch" = x86_64 ] && command -v strip > /dev/null; then strip --strip-debug "$dir/Scrt1.o" "$dir/libunwind.a" "$dir/libc_nonshared.a" 2> /dev/null || true; fi
	if [ "$arch" != x86_64 ] && [ -x "$LLVM_BIN/llvm-strip" ]; then "$LLVM_BIN/llvm-strip" --strip-debug "$dir/Scrt1.o" "$dir/libunwind.a" "$dir/libc_nonshared.a" 2> /dev/null || true; fi
	rm -f "$dir/crti.o" "$dir/crtn.o" "$dir/libc.so"
	rm -rf "$work"
	echo "$stamp" > "$dir/.crt-stamp"
}

# Milestone M7: cross builds from Linux (docs/gpu/blitz-design.md 12, M7). Zig is the C
# compiler and linker of every target (platforms/blitz/cross/zigcc.sh, linked as
# <target>-cc and -ar into $OUT/cross/bin); Rust needs only `rustup target add`.
CROSS_TARGETS=${BOINK_CROSS_TARGETS:-x86_64-pc-windows-gnullvm aarch64-apple-darwin x86_64-apple-darwin aarch64-unknown-linux-gnu}
# The cargo profile of cross-deps and cross-host: release (the tests' `cross`), or dist for a
# release's hosts (scripts/package-blitz.sh build cross-deps:TRIPLE and cross:TRIPLE).
CROSS_PROFILE=${CROSS_PROFILE:-release}
LLVM_BIN=$(ls -d "$(rustc --print sysroot 2> /dev/null)"/lib/rustlib/*/bin 2> /dev/null | head -1)
roc_target_of() {
	case $1 in
	x86_64-unknown-linux-gnu) echo x64glibc ;;
	aarch64-unknown-linux-gnu) echo arm64glibc ;;
	x86_64-pc-windows-gnullvm) echo x64mingw ;;
	aarch64-apple-darwin) echo arm64mac ;;
	x86_64-apple-darwin) echo x64mac ;;
	*) return 1 ;;
	esac
}
crt_format_of() {
	case $1 in
	x86_64-unknown-linux-gnu) echo elf-x86_64 ;;
	aarch64-unknown-linux-gnu) echo elf-aarch64 ;;
	x86_64-pc-windows-*) echo coff-x86_64 ;;
	aarch64-apple-darwin) echo macho-arm64 ;;
	x86_64-apple-darwin) echo macho-x86_64 ;;
	esac
}
target_installed() { [ -d "$(rustc --print sysroot)/lib/rustlib/$1/lib" ]; }
# Run "$@" with cargo and cc-rs pointed at Zig for target $1.
with_cross() {
	local t=$1 u T
	shift
	u=$(echo "$t" | tr - _)
	T=$(echo "$t" | tr a-z- A-Z_)
	mkdir -p "$OUT/cross/bin"
	ln -sf "$ROOT/$PF/cross/zigcc.sh" "$OUT/cross/bin/$t-cc"
	ln -sf "$ROOT/$PF/cross/zigcc.sh" "$OUT/cross/bin/$t-ar"
	env "CC_$u=$OUT/cross/bin/$t-cc" "AR_$u=$OUT/cross/bin/$t-ar" "CARGO_TARGET_${T}_LINKER=$OUT/cross/bin/$t-cc" \
		BOINK_ZIG="$ROOT/tools/zig/zig" ZIG_GLOBAL_CACHE_DIR="$OUT/cross/zig-global" ZIG_LOCAL_CACHE_DIR="$OUT/cross/zig-local" \
		MACOSX_DEPLOYMENT_TARGET=11.0 CARGO_TARGET_DIR="$OUT/cross-target" "$@"
}

# The MinGW C runtime and import libraries of x64mingw (main.roc) from Zig's link line of
# a program that names the host's system libraries (rustc --print native-static-libs).
WIN_LIBS="kernel32 user32 shell32 gdi32 advapi32 opengl32 bcrypt ntdll userenv ws2_32 dbghelp api-ms-win-core-synch-l1-2-0"
mingw_files() { # dir
	local dir=$1 work=$OUT/cross/mingw line f stamp args=()
	stamp="zig $(tools/zig/zig version) $WIN_LIBS"
	if [ -f "$dir/.crt-stamp" ] && [ "$(cat "$dir/.crt-stamp")" = "$stamp" ]; then return 0; fi
	rm -rf "$work"
	mkdir -p "$work" "$dir"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	for f in $WIN_LIBS; do args+=("-l$f"); done
	line=$(cd "$work" && ZIG_GLOBAL_CACHE_DIR="$OUT/cross/zig-global" ZIG_LOCAL_CACHE_DIR="$work/zl" "$ROOT/tools/zig/zig" cc -target x86_64-windows-gnu t.c -o t.exe "${args[@]}" -lunwind --verbose 2>&1 | grep '^lld-link' | tr ' ' '\n')
	for f in $(printf '%s\n' "$line" | grep -E '/(crt2\.obj|[^/]*\.lib)$' | grep -v '/ubsan_rt.lib$' | grep -v "/t.lib$"); do
		case $f in /*) ;; *) f=$work/$f ;; esac
		[ -f "$f" ] || f=$ROOT/${f#"$work"/}
		cp "$f" "$dir/"
	done
	[ -f "$dir/crt2.obj" ] && [ -f "$dir/libmingw32.lib" ] || { echo "blitz: no MinGW runtime in zig's link line" >&2; return 1; }
	rm -rf "$work"
	echo "$stamp" > "$dir/.crt-stamp"
}

# Is $1 an executable of target $2 (by its header)?
exe_kind() { # file target
	python3 -I - "$1" "$2" <<-'PY'
		import struct, sys
		d = open(sys.argv[1], 'rb').read(4096)
		t = sys.argv[2]
		if t.endswith('windows-gnullvm'):
		    # A PE32+ x86_64 file of the GUI subsystem (2, at 68 in the optional header), so
		    # that no console window opens (platforms/blitz/host/src/console.rs).
		    pe = struct.unpack_from('<I', d, 0x3c)[0] if d[:2] == b'MZ' else 0
		    ok = d[pe:pe + 6] == b'PE\0\0\x64\x86' and struct.unpack_from('<H', d, pe + 24 + 68)[0] == 2
		elif t.startswith('aarch64-unknown-linux'):
		    ok = d[:4] == b'\x7fELF' and struct.unpack_from('<H', d, 18)[0] == 183
		else:
		    ok = False
		sys.exit(0 if ok else 1)
	PY
}

# A copy of the platform two levels below the repository (so its package paths hold), in
# which the macOS targets link with libhost.a alone (no SDK here), every other target as
# main.roc has it; its targets/ are the platform's. Apps are copied next to it.
cross_platform() { # dir
	local dir=$1
	rm -rf "$dir"
	mkdir -p "$dir"
	cp "$PF"/*.roc "$dir/"
	ln -s "$ROOT/$PF/targets" "$dir/targets"
	python3 -I - "$dir/main.roc" <<-'PY'
		import re, sys
		p = sys.argv[1]
		s = open(p).read()
		s = re.sub(r'((?:x64|arm64)mac): \{\s*inputs: \[[^\]]*\]', r'\1: {\n\t\t\tinputs: ["libhost.a", app]', s)
		open(p, 'w').write(s)
	PY
}

cross_app() { # dir src [key] -> prints the copied app's path
	# In apps/KEY/ with the files next to it (its modules, imported CSS).
	local key=${3:-$(basename "$2" .roc)} d
	d=$1/apps/$key
	rm -rf "$d"
	mkdir -p "$d"
	find "$(dirname "$2")" -maxdepth 1 -type f ! -name '*.expected' -exec cp {} "$d/" \;
	sed -e 's#platform "[^"]*"#platform "../../main.roc"#' -e 's#"\(\.\./\)*packages/#"../../../../packages/#g' "$2" > "$d/$(basename "$2")"
	echo "$d/$(basename "$2")"
}

# The compiler-rt check of a cross target (as `crt`): the app object of target $2 from
# the Archive copy of the platform, the target's libhost.a and engine.
cross_crt() { # rust target, roc target, app sources...
	local t=$1 rt=$2 dir=$ROOT/.tmp/blitz-crt-x engine args=() nmb=nm
	shift 2
	rm -rf "$dir"
	mkdir -p "$dir/targets/$rt"
	cp "$PF"/*.roc "$dir/"
	python3 -I - "$dir/main.roc" "$rt" <<-'PY'
		import re, sys
		p, rt = sys.argv[1], sys.argv[2]
		s = open(p).read()
		s = re.sub(rt + r': \{\s*inputs: \[[^\]]*\],\s*output: Exe,\s*\}', rt + ': { inputs: [app], output: Archive }', s)
		open(p, 'w').write(s)
	PY
	for src in "$@"; do
		local app
		app=$(cross_app "$dir" "$src")
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --target="$rt" --output="$dir/$(basename "$src" .roc).a" "$app" > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; return 1; }
		args+=(--app "$dir/$(basename "$src" .roc).a")
	done
	engine=$(newest "$OUT/cross-target/$t/release/build" libboink_engine.a)
	[ -n "$LLVM_BIN" ] && nmb=$LLVM_BIN/llvm-nm
	python3 -I scripts/blitz-crt.py --roc "$ROC" --format "$(crt_format_of "$t")" --nm "$nmb" --host "$OUT/cross-target/$t/release/libhost.a" --engine "$engine" "${args[@]}"
}

# `scripts/blitz.sh cross [TARGET...]`: per target, the scheduler's unit tests linked
# (boink-sched; the binary waits in $OUT/cross/<target>/ for a run on that OS), the host's
# static library (platforms/blitz/targets/<roc target>/libhost.a), the counter example
# linked by `roc build --target=...` where the toolchain allows it (Windows, AArch64
# Linux), and the compiler-rt check. macOS stops at the final Mach-O link: it needs
# libobjc and the frameworks of Apple's SDK, which is not downloaded; the step checks
# that every symbol left undefined is one of theirs. A target rustup has not installed is
# skipped (exit 77 when all were).
cross() {
	local fails=0 done=0 skipped=0 t rt
	local targets=("$@")
	[ ${#targets[@]} -eq 0 ] && targets=($CROSS_TARGETS)
	sources
	mkdir -p "$OUT/cross"
	for t in "${targets[@]}"; do
		rt=$(roc_target_of "$t") || { echo "blitz: cross: no Roc target for $t"; fails=$((fails + 1)); continue; }
		if ! target_installed "$t"; then
			echo "blitz: cross $t: skipped (rustup target add $t)"
			skipped=$((skipped + 1))
			continue
		fi
		local out=$OUT/cross/$t log=$OUT/cross/$t.log
		mkdir -p "$out"
		: > "$log"
		echo "blitz: cross $t ($rt)"
		# 1. The scheduler's unit tests, linked for the target.
		if ! (cd "$PF/sched" && with_cross "$t" "$CARGO" test --release -j6 --no-run --target "$t" --message-format=json) > "$out/sched-build.json" 2>> "$log"; then
			echo "blitz: FAIL cross $t: boink-sched tests did not build"; tail -20 "$log"; fails=$((fails + 1)); continue
		fi
		local tests
		tests=$(python3 -I -c 'import json,sys
for l in open(sys.argv[1]):
    try: m = json.loads(l)
    except ValueError: continue
    if m.get("reason") == "compiler-artifact" and m.get("executable") and m["target"]["name"] == "boink_sched": print(m["executable"])' "$out/sched-build.json" | tail -1)
		case $tests in
		*.exe) cp "$tests" "$out/boink-sched-tests.exe" ;;
		?*) cp "$tests" "$out/boink-sched-tests" ;;
		esac
		# 2. The host's static library (build.rs builds the Zig engine for the target).
		if ! CROSS_PROFILE=release cross_host "$t" >> "$log" 2>&1; then
			echo "blitz: FAIL cross $t: the host did not build"; grep -E '^error' -A5 "$log" | head -30; fails=$((fails + 1)); continue
		fi
		mkdir -p "$PF/targets/$rt"
		cp "$OUT/cross-target/$t/release/libhost.a" "$PF/targets/$rt/libhost.a"
		echo "  host: $PF/targets/$rt/libhost.a ($(du -m "$PF/targets/$rt/libhost.a" | cut -f1) MB), boink-sched tests: $(ls "$out" | grep boink-sched-tests || echo none)"
		# 3. The C runtime and an app.
		local dir=$ROOT/.tmp/blitz-cross app exe=$out/counter
		case $t in
		*windows*) mingw_files "$PF/targets/$rt" || { fails=$((fails + 1)); continue; }; exe=$out/counter.exe ;;
		aarch64-unknown-linux-gnu) crt_files "$PF/targets/$rt" aarch64 || { fails=$((fails + 1)); continue; } ;;
		esac
		cross_platform "$dir"
		app=$(cross_app "$dir" examples/blitz/counter_l3/counter.roc)
		rm -f "$exe"
		if scripts/roc-ok.sh "$ROC" build $ROC_LOWER --target="$rt" --output="$exe" "$app" > "$out/roc-build.log" 2>&1; then
			if exe_kind "$exe" "$t"; then
				echo "  counter: linked, $(du -m "$exe" | cut -f1) MB: $exe"
			else
				echo "blitz: FAIL cross $t: $exe is not an executable of $t"; fails=$((fails + 1)); continue
			fi
		else
			case $t in
			*apple-darwin)
				# Without the SDK the link stops at libobjc and the frameworks; nothing else
				# may be missing (macsyms.py classes every external symbol of libhost.a).
				local syms
				if ! grep -q 'undefined symbol: _objc_' "$out/roc-build.log" || ! syms=$(python3 -I "$PF/cross/macsyms.py" "$LLVM_BIN/llvm-nm" "$ROC" "$PF/targets/$rt/libhost.a"); then
					echo "blitz: FAIL cross $t: the link failed for another reason"; printf '%s\n' "${syms:-}"; tail -20 "$out/roc-build.log"; fails=$((fails + 1)); continue
				fi
				echo "  counter: the Mach-O link stops where the SDK starts, as expected: $syms"
				;;
			*) echo "blitz: FAIL cross $t: roc build --target=$rt failed"; tail -20 "$out/roc-build.log"; fails=$((fails + 1)); continue ;;
			esac
		fi
		# 4. compiler-rt and symbol clashes on this target.
		if cross_crt "$t" "$rt" examples/blitz/counter_l3/counter.roc > "$out/crt.log" 2>&1; then
			sed 's/^/  /' "$out/crt.log"
		else
			echo "blitz: FAIL cross $t: the compiler-rt check"; cat "$out/crt.log"; fails=$((fails + 1)); continue
		fi
		done=$((done + 1))
	done
	echo "blitz: cross $done built, $skipped skipped, $fails failed (of ${#targets[@]})"
	[ $fails -eq 0 ] || return 1
	[ $done -gt 0 ] || return 77
}

# `scripts/blitz.sh windows-bundle`: the Windows test bundle (M7), cross-built here for a
# run on a Windows machine (tests/blitz/README-os.md): every app of the Blitz scripts
# (`roc build --target=x64mingw`), the scripts with their expected outputs and goldens,
# the scheduler's unit tests, tests/blitz/windows/run.ps1 (the harness scripts, the
# window smoke checks) and uia-check.ps1 (UI Automation), zipped in
# .tmp/blitz/roc-boink-blitz-windows-tests.zip.
windows_bundle() {
	local t=x86_64-pc-windows-gnullvm rt=x64mingw b=$OUT/windows-bundle dir=$ROOT/.tmp/blitz-cross e src name app built=" "
	cross "$t" || return $?
	rm -rf "$b"
	mkdir -p "$b/bin" "$b/tests/blitz"
	cp "$OUT/cross/$t/boink-sched-tests.exe" "$b/bin/"
	cp tests/blitz/windows/run.ps1 tests/blitz/windows/uia-check.ps1 "$b/"
	: > "$b/ui.list"
	for e in "${UI[@]}"; do
		name=${e%% *} src=${e#* }
		app=$(basename "$(dirname "$src")")-$(basename "$src" .roc)
		case $src in examples/blitz/*) app=$(basename "$src" .roc) ;; esac
		if [ "${built#* $src }" = "$built" ]; then
			scripts/roc-ok.sh "$ROC" build $ROC_LOWER --target=$rt --output="$b/bin/$app.exe" "$(cross_app "$dir" "$src" "$app")" > "$OUT/cross/bundle-$app.log" 2>&1 || { tail -20 "$OUT/cross/bundle-$app.log"; echo "blitz: FAIL windows-bundle: $src did not build"; return 1; }
			built="$built$src "
		fi
		mkdir -p "$b/tests/blitz/$(dirname "$name")"
		cp "$(script_of "$name").txt" "$(script_of "$name").expected" "$b/tests/blitz/$(dirname "$name")/"
		echo "$name $app" >> "$b/ui.list"
	done
	for e in tests/blitz/m*/goldens; do mkdir -p "$b/$e" && cp -R "$e/." "$b/$e/"; done
	python3 -I - "$b" "$OUT/roc-boink-blitz-windows-tests.zip" <<-'PY'
		import os, sys, zipfile
		root, out = sys.argv[1], sys.argv[2]
		with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
		    for d, _, fs in os.walk(root):
		        for f in fs:
		            p = os.path.join(d, f)
		            z.write(p, os.path.join('roc-boink-blitz-windows-tests', os.path.relpath(p, root)))
	PY
	echo "blitz: windows-bundle: $(ls "$b/bin" | wc -l | tr -d ' ') executables, $(wc -l < "$b/ui.list" | tr -d ' ') harness scripts: $OUT/roc-boink-blitz-windows-tests.zip ($(du -m "$OUT/roc-boink-blitz-windows-tests.zip" | cut -f1) MB)"
}

# The spec host (docs/BOINK_SPECS.md 6.2, SP3): the host with cargo feature `spec` (the spec
# driver, `--boink-spec FILE`) in $PF/targets/spec/<rt>/ with the C runtime of `host`, and
# $PF/spec.roc, main.roc with that inputs_dir (`--replace-dep` of a spec's app;
# scripts/spec-driver.sh). The same target directory as `host` (only the host crate and its
# engine build again). The release profile (a checkout's specs) builds the plain host first and
# again after, so target/release/libhost.a stays the plain host (its size is the release row).
# The dist profile (scripts/release-spec.sh, Linux only) is the profile of a release's hosts:
# its LTO drops the unused Wayland bindings, so no name of KDE's protocols (LGPL) is in
# libhost.a (scripts/blitz-licenses.py).
spec_host() { # release|dist
	local profile=$1 dir=$PF/targets/spec/$RT f
	case $profile in
	release) host > /dev/null || return 1 ;;
	dist) sources >&2 || return 1 ;;
	*) echo "blitz: spec-host: no profile $profile (release, dist)" >&2; return 2 ;;
	esac
	(cd "$PF/host" && "$CARGO" build --profile "$profile" -j6 --features spec) >&2 || return 1
	mkdir -p "$dir"
	cp "$CARGO_TARGET_DIR/$profile/libhost.a" "$dir/libhost.a.spec.$$"
	if [ "$profile" = release ]; then
		(cd "$PF/host" && "$CARGO" build --release -j6) >&2 || return 1
		cmp -s "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a" || { echo "blitz: spec-host: the plain libhost.a changed after the spec build" >&2; return 1; }
		for f in "$TARGET"/*; do [ "$(basename "$f")" = libhost.a ] || put "$f" "$dir/$(basename "$f")"; done
	else
		python3 -I scripts/hosted-check.py "$PF/main.roc" "$dir/libhost.a.spec.$$" >&2 || return 1
		crt_files "$dir" "$(uname -m)" >&2 || return 1
	fi
	put "$dir/libhost.a.spec.$$" "$dir/libhost.a"
	rm -f "$dir/libhost.a.spec.$$"
	sed 's#inputs_dir: "targets/"#inputs_dir: "targets/spec/"#' "$PF/main.roc" > "$PF/spec.roc.$$"
	grep -q 'inputs_dir: "targets/spec/"' "$PF/spec.roc.$$" || { echo "blitz: spec-host: no inputs_dir in $PF/main.roc" >&2; return 1; }
	put "$PF/spec.roc.$$" "$PF/spec.roc"
	rm -f "$PF/spec.roc.$$"
	echo "$ROOT/$PF/spec.roc"
}

# put SRC DST: DST becomes a copy of SRC, by a rename and only when they differ, so a link
# that reads DST meanwhile (another job of this tree) sees the old file or the new one.
put() {
	cmp -s "$1" "$2" && return 0
	cp -p "$1" "$2.tmp.$$" && mv "$2.tmp.$$" "$2"
}

# with_host_lock CMD...: CMD holding .tmp/blitz/host.lock, so two jobs of this tree (the
# spec-blitz-mutants parts, blitz-host or blitz-test-N beside spec-blitz) do not
# build the host's cargo flavors over each other: the plain and spec builds write the
# same target/release/libhost.a, and boink-bin may build boink into $OUT/boink. Re-entrant
# (HOST_LOCKED, exported for the commands CMD runs): a second flock on a second open of the
# file would wait on its own holder. The lock is let go when CMD ends, so a test that runs
# after `host` does not hold it.
with_host_lock() {
	if [ -n "${HOST_LOCKED:-}" ]; then
		"$@"
		return
	fi
	exec 7> "$OUT/host.lock"
	flock 7
	export HOST_LOCKED=1
	"$@"
	local rc=$?
	unset HOST_LOCKED
	exec 7>&-
	return $rc
}

# The plain host into $TARGET, under the host lock.
host() { with_host_lock host_build; }
host_build() {
	[ -n "$RT" ] || { echo "blitz: no host target for $OS $(uname -m)"; return 1; }
	sources
	(cd "$PF/host" && "$CARGO" build --release -j6)
	mkdir -p "$TARGET"
	put "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a"
	# libhost.a defines every hosted function of main.roc (AW2).
	python3 -I scripts/hosted-check.py "$PF/main.roc" "$TARGET/libhost.a"
	case $OS in
	# roc links a glibc executable from the inputs in main.roc only (no -lc).
	Linux) crt_files "$TARGET" "$(uname -m)" ;;
	# roc links with its own libSystem stub; libobjc and the frameworks come from this
	# Mac's SDK (main.roc's arm64mac/x64mac inputs; never shipped).
	Darwin) mac_sdk_stubs "$TARGET" ;;
	esac
	echo "blitz: $TARGET ready"
}
# The first job of a cold `host` (CI7): the sources and every dependency of the host crate,
# as host_build's cargo command builds them (scripts/cargo-deps.sh); `cross-deps TRIPLE` the
# same for a cross build (exit 77 without the rustup target, as `cross`).
host_deps() { sources && (cd "$PF/host" && "$ROOT/scripts/cargo-deps.sh" "$CARGO" build --release -j6); }
cross_deps() { # rust target
	sources || return 1
	target_installed "$1" || { echo "blitz: cross-deps $1: skipped (rustup target add $1)"; return 77; }
	(cd "$PF/host" && with_cross "$1" "$ROOT/scripts/cargo-deps.sh" "$CARGO" build --profile "$CROSS_PROFILE" -j6 --target "$1")
}
# The host for rust target $1 with CROSS_PROFILE: $OUT/cross-target/$1/$CROSS_PROFILE/libhost.a.
cross_host() { # rust target
	target_installed "$1" || { echo "blitz: cross-host $1: skipped (rustup target add $1)"; return 77; }
	(cd "$PF/host" && with_cross "$1" "$CARGO" build --profile "$CROSS_PROFILE" -j6 --target "$1")
}
# The C runtime files of a Roc target (crt-files): the glibc start files on Linux, the MinGW
# runtime and import libraries for x64mingw.
crt_files_of() { # roc target
	case $1 in
	x64glibc) crt_files "$PF/targets/$1" x86_64 ;;
	arm64glibc) crt_files "$PF/targets/$1" aarch64 ;;
	x64mingw) mingw_files "$PF/targets/$1" ;;
	*) echo "blitz: crt-files: no C runtime files for $1 (x64glibc, arm64glibc, x64mingw)" >&2; return 2 ;;
	esac
}

# The .tbd stubs of libobjc, libiconv and the frameworks the host links (rustc
# --print native-static-libs on aarch64-apple-darwin), from the SDK of this Mac.
MAC_FRAMEWORKS="AppKit ApplicationServices Carbon CoreFoundation CoreGraphics CoreText CoreVideo Foundation Metal QuartzCore Security"
mac_sdk_stubs() { # dir
	local dir=$1 sdk f
	sdk=$(xcrun --sdk macosx --show-sdk-path 2> /dev/null) || { echo "blitz: no macOS SDK (xcode-select --install)"; return 1; }
	cp "$sdk/usr/lib/libobjc.tbd" "$sdk/usr/lib/libiconv.tbd" "$dir/"
	for f in $MAC_FRAMEWORKS; do
		cp "$sdk/System/Library/Frameworks/$f.framework/$f.tbd" "$dir/$f.tbd" || { echo "blitz: $f.tbd is not in $sdk"; return 1; }
	done
}

# boink (zig/boink): $BOINK, else the repository's zig-out/bin/boink, else built by
# zig/boink/build.zig (its module list, BK1) into $OUT/boink (its own cache; nothing in the tree).
boink_bin() {
	if [ -n "${BOINK:-}" ]; then echo "$BOINK"; return; fi
	if [ -x zig-out/bin/boink ]; then echo "$ROOT/zig-out/bin/boink"; return; fi
	ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global-cache" "$ROOT/tools/zig/zig" build --build-file "$ROOT/zig/boink/build.zig" \
		--prefix "$OUT/boink" --cache-dir "$OUT/boink/cache" >&2 || return 1
	echo "$OUT/boink/bin/boink"
}

# The binary of an app: NAME for NAME.roc, DIR-NAME for an app of a template directory;
# with BOINK_DEV=1 (the dev build) in $OUT/bin/dev/.
exe_of() { # src
	local src=$1 dir bin=$OUT/bin
	dir=$(dirname "$src")
	[ "${BOINK_DEV:-}" != 1 ] || bin=$OUT/bin/dev
	if compgen -G "$dir/*.boink" > /dev/null; then
		echo "$bin/$(basename "$dir")-$(basename "$src" .roc)"
	else
		echo "$bin/$(basename "$src" .roc)"
	fi
}

# Build an app. A directory with .boink templates is built by boink (docs/TEMPLATES_DESIGN.md 6).
# The platform reads what the app's `main` gives: `ops` (a template app, or ops written by
# hand) in place of lowering `view`. BOINK_DEV=1: the dev build, as `boink dev` makes it
# (`boink build --dev-keep`: `dev: {}` in the copy's `App.{ ... }`, so the platform turns on
# the host's dev mode level 2 and reads `keep`; a generated `keep` when the app gives none).
build_app() { # src -> prints the binary path
	local src=$1 exe log cmd=()
	exe=$(exe_of "$src")
	log=$OUT/build-$(basename "$(dirname "$exe")")-$(basename "$exe").log
	mkdir -p "$(dirname "$exe")"
	rm -f "$exe"
	cmd=(scripts/roc-ok.sh "$ROC" build $ROC_LOWER)
	if [ "${BOINK_DEV:-}" = 1 ]; then
		cmd=("$(boink_bin)" build --roc="$ROC" --dev-keep)
	elif compgen -G "$(dirname "$src")/*.boink" > /dev/null; then
		cmd=("$(boink_bin)" build --roc="$ROC")
	fi
	"${cmd[@]}" --output="$exe" "$src" > "$log" 2>&1 || { cat "$log" >&2; return 1; }
	[ -x "$exe" ] || { cat "$log" >&2; echo "blitz: $src: no binary" >&2; return 1; }
	echo "$exe"
}

# The Zig engine the plain host links: its build script's out dir, as cargo names it (the
# `spec` host has its own, so the newest engine need not be the plain host's).
plain_engine() {
	(cd "$PF/host" && "$CARGO" build --release -j6 --message-format=json 2> /dev/null) | python3 -I -c 'import json, os, sys
dirs = [m["out_dir"] for m in map(json.loads, sys.stdin) if m.get("reason") == "build-script-executed" and "#roc-boink-blitz-host@" in m["package_id"]]
assert dirs, "no build script output of the host"
print(os.path.join(dirs[-1], "libboink_engine.a"))'
}

# The compiler-rt check (scripts/blitz-crt.py): no global symbol defined strong by two of
# the Roc app and builtins, the Zig engine and Rust. The app object comes from a copy of the
# platform whose x64glibc target is `output: Archive` (roc keeps no object of an Exe build),
# in .tmp/blitz-crt/ (two levels deep, like platforms/blitz, so the package paths hold).
crt() { # app sources...; the linked binaries are $OUT/bin/<name>
	local dir=$ROOT/.tmp/blitz-crt engine args=()
	rm -rf "$dir"
	mkdir -p "$dir/targets/$RT"
	cp "$PF"/*.roc "$dir/"
	python3 -I - "$dir/main.roc" "$RT" <<-'PY'
		import re, sys
		p, rt = sys.argv[1], sys.argv[2]
		s = open(p).read()
		s = re.sub(rt + r': \{[^}]*\}', rt + ': { inputs: [app], output: Archive }', s, flags=re.S)
		open(p, 'w').write(s)
	PY
	for src in "$@"; do
		local name
		name=$(basename "$src" .roc)
		sed -e 's#platform "[^"]*"#platform "main.roc"#' -e 's#"\(\.\./\)*packages/#"../../packages/#g' "$src" > "$dir/$name.roc"
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --output="$dir/$name.a" "$dir/$name.roc" > "$dir/$name.log" 2>&1 || { cat "$dir/$name.log"; return 1; }
		args+=(--app "$dir/$name.a" --bin "$OUT/bin/$name")
	done
	engine=$(plain_engine) || return 1
	local fmt nmb=nm
	fmt=$(crt_format_of "$NATIVE")
	case $fmt in elf-x86_64) ;; *) nmb=$LLVM_BIN/llvm-nm ;; esac
	python3 -I scripts/blitz-crt.py --roc "$ROC" --format "$fmt" --nm "$nmb" --host "$CARGO_TARGET_DIR/release/libhost.a" --engine "$engine" "${args[@]}"
}

# The head of `test` (sub-command unit): host, the unit tests, the glue check, the M0 apps'
# scripts and the compiler-rt check. Sets UNIT_FAILS (a failing build or unit test exits).
unit_tests() {
	host
	echo "blitz: zig test of the op buffer"
	tools/zig/zig test "$PF/engine/ops.zig" --cache-dir "$OUT/zig-cache" --global-cache-dir "$OUT/zig-global-cache"
	echo "blitz: cargo test of the host"
	(cd "$PF/host" && "$CARGO" test --release -j6)
	echo "blitz: cargo test of the scheduler (boink-sched)"
	(cd "$PF/sched" && "$CARGO" test --release -j6)
	glue --check
	local srcs=()
	UNIT_FAILS=0
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		srcs+=("$1")
		local got=$OUT/$(basename "$2" .txt).out
		local code=0
		timeout 60 "$exe" --boink-check --boink-script "$2" > "$got" 2> "$got.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "blitz: FAIL $1 with $2 (exit $code)"
			cat "$got" "$got.err"
			UNIT_FAILS=$((UNIT_FAILS + 1))
		elif ! diff -u "$3" "$got"; then
			echo "blitz: FAIL $1: the output differs from $3 (scripts/blitz.sh bless rewrites it)"
			UNIT_FAILS=$((UNIT_FAILS + 1))
		else
			echo "blitz: pass $1 ($(grep -c '^> ' "$got") steps; $(tail -1 "$got" | sed 's/^> //'))"
		fi
	done
	names || UNIT_FAILS=$((UNIT_FAILS + 1))
	crt "${srcs[@]}" || UNIT_FAILS=$((UNIT_FAILS + 1))
}

# XS1d, XS1 (f): tag and attribute names from the model (tests/blitz/m0/names.roc; the XS1 (f)
# probe's payloads TAG|NAME|VALUE, with |hole for a text hole in the element) on the plain host.
# The engine and `View.render` refuse a name that is none (names.zig), so every payload keeps
# the render law, which the harness checks after each step. Columns after the payload, of a
# --boink-ui run: `law` the script passes; first the mount, then a switch away from the
# payload. And no payload panics the reader or ends in the fatal error of a ref that names no
# node (exit 3): that error is tested on both appliers by the spec host mutants parser-protos
# and opdom-ref-path.
names() {
	local exe out=$OUT/names code fails=0 runs=0 p mount swap k want esc
	exe=$(build_app tests/blitz/m0/names.roc) || return 1
	mkdir -p "$out"
	while IFS=$'\t' read -r p mount swap; do
		esc=${p//\"/\\\"}
		code=0
		timeout 60 "$exe" --boink-run "$p" > "$out/out" 2> "$out/err" || code=$?
		runs=$((runs + 1))
		[ $code -eq 0 ] || { echo "blitz: FAIL names --boink-run $p: exit $code"; tail -3 "$out/err"; fails=$((fails + 1)); }
		for k in mount swap; do
			want=$mount
			printf 'args "%s"\nexpect count span 1\n' "$esc" > "$out/ui.txt"
			if [ $k = swap ]; then
				want=$swap
				printf 'click #swap\nexpect text #key "div|title|v"\n' >> "$out/ui.txt"
			fi
			code=0
			timeout 60 "$exe" --boink-ui "$out/ui.txt" > "$out/out" 2> "$out/err" || code=$?
			runs=$((runs + 1))
			{ [ "$want" = law ] && [ $code -eq 0 ]; } || { echo "blitz: FAIL names --boink-ui $p ($k): exit $code, expected $want"; tail -n 3 "$out/out" "$out/err"; fails=$((fails + 1)); }
		done
	done < tests/blitz/m0/names.tsv
	[ $runs -eq 36 ] || { echo "blitz: FAIL names: $runs runs, expected 36"; fails=$((fails + 1)); }
	[ $fails -eq 0 ] && echo "blitz: pass names ($runs runs, the render law held, no panic)"
	[ $fails -eq 0 ]
}

test_all() {
	unit_tests
	local fails=$UNIT_FAILS
	fiberpf || fails=$((fails + 1))
	scripted || fails=$((fails + 1))
	ui || fails=$((fails + 1))
	sets || fails=$((fails + 1))
	dev_test || fails=$((fails + 1))
	net || fails=$((fails + 1))
	real || fails=$((fails + 1))
	[ $fails -eq 0 ] && echo "blitz: all passed"
	[ $fails -eq 0 ]
}

# The fiber test platform (tests/blitz/fiberpf, a port of tests/dvui/fiberpf): the Roc
# app at --opt speed and dev, a Rust host on boink-sched per build, then the runs of the
# DVUI suite (build.zig fiberpf) with their expected exit codes (3: the host's controlled
# fatal exit) and, after a second `:`, a text the output must hold.
fiberpf() {
	local dir=$OUT/fiberpf fails=0 runs=0
	rm -rf "$dir/stage"
	mkdir -p "$dir/stage"
	cp tests/blitz/fiberpf/app.roc "$dir/stage/"
	cp -r tests/blitz/fiberpf/pf "$dir/stage/"
	python3 -I tests/blitz/fiberpf/genbig.py 1024 "$dir/stage/Big.roc"
	for opt in speed dev; do
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --target="$RT" --opt=$opt --output="$dir/app-$opt.a" "$dir/stage/app.roc" > "$dir/build-$opt.log" 2>&1 || { cat "$dir/build-$opt.log"; return 1; }
		(cd tests/blitz/fiberpf/host && FIBERPF_APP="$dir/app-$opt.a" CARGO_TARGET_DIR="$dir/target-$opt" "$CARGO" build --release -j6 -q)
		local exe=$dir/target-$opt/release/fiberpf
		local seven=0
		[ $opt = speed ] && seven=200
		# Without the canary, where an overflow lands depends on the frame layout: in Roc
		# code (the task is abandoned, exit 0) or inside malloc (in_host set, the controlled
		# fatal exit 3). Each build always gives the same one, but a change of a frame on
		# the fiber's path moves it, so `5 0 0 4096` and `5 0 0` accept both (FB1, FB1b).
		# With `host KiB` 48 the allocator path uses 48 KiB of stack (main.rs
		# `use_host_stack`), more than a level of the recursion: the overflow always lands
		# in host code. Without the canary it is the controlled fatal exit, on both stacks;
		# with it the canary (64 KiB margin) abandons the task first.
		local fatal="stack overflow inside host code"
		for spec in "1 1 0:0" "4 1 0:0" "6 1 0:0" "7 1 $seven:0" "2 1 0:0" "2 0 0:0" "3 1 0:0" "3 0 0:0" "5 1 0:0" "5 1 0:0" "5 1 0:0" "5 0 0 4096:0|3" "5 0 0:0|3" \
			"5 0 0 - - 48:3:$fatal" "5 0 0 4096 - 48:3:$fatal" "5 1 0 - - 48:0"; do
			local args=${spec%%:*} want=${spec#*:} says= code=0
			case $want in *:*) says=${want#*:} want=${want%%:*} ;; esac
			runs=$((runs + 1))
			timeout 60 "$exe" $args > "$dir/out" 2>&1 || code=$?
			if ! grep -qxE "$want" <<<"$code"; then
				echo "blitz: FAIL fiberpf --opt=$opt $args: exit $code, expected $want"
				tail -5 "$dir/out"
				fails=$((fails + 1))
			elif [ -n "$says" ] && ! grep -qF -- "$says" "$dir/out"; then
				echo "blitz: FAIL fiberpf --opt=$opt $args: the output does not say: $says"
				tail -5 "$dir/out"
				fails=$((fails + 1))
			fi
		done
	done
	echo "blitz: fiberpf $((runs - fails)) of $runs runs passed"
	[ $fails -eq 0 ]
}

scripted() {
	tests/blitz/scripted/run.sh "$ROC" "$OUT/scripted"
}

# Milestone M4: the real IO suite. The CLI ports and the sched apps, built into one directory.
REAL_APPS=(stdio lines tool fsprobe wsprobe storeprobe storewatch openprobe)
REAL_SCHED=(dashboard search uploads checks signup chat ticker)
real() {
	local dir=$OUT/real/bin a
	mkdir -p "$dir"
	for a in "${REAL_APPS[@]}"; do
		rm -f "$dir/$a"
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --output="$dir/$a" "tests/blitz/real/apps/$a.roc" > "$OUT/real/build-$a.log" 2>&1 || { cat "$OUT/real/build-$a.log"; echo "blitz: FAIL real: $a did not build"; return 1; }
	done
	for a in "${REAL_SCHED[@]}"; do
		rm -f "$dir/$a"
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --output="$dir/$a" "tests/blitz/sched/apps/$a.roc" > "$OUT/real/build-$a.log" 2>&1 || { cat "$OUT/real/build-$a.log"; echo "blitz: FAIL real: $a did not build"; return 1; }
	done
	for a in links opener; do
		rm -f "$dir/$a"
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --output="$dir/$a" "tests/blitz/$a/$a.roc" > "$OUT/real/build-$a.log" 2>&1 || { cat "$OUT/real/build-$a.log"; echo "blitz: FAIL real: $a did not build"; return 1; }
	done
	sh tests/blitz/real/run.sh "$dir"
}

net() {
	sh tests/blitz/net/run.sh "$CARGO"
}

# The Blitz scripts on a real Blitz document (no window). Each app is built once per run.
# NAME is DIR/NAME or a bare NAME (matched against the names in UI, e.g. textsync).
ui() { # names (default: all); BLESS=1 writes the expected outputs and the goldens
	local fails=0 pass=0 names=("$@") built=" " list=()
	if [ ${#names[@]} -eq 0 ]; then
		for e in "${UI[@]}"; do names+=("${e%% *}"); done
	fi
	mkdir -p "$OUT/ui" "$ROOT/.tmp/screens/blitz-m2" "$ROOT/.tmp/screens/blitz-m3"
	for name in "${names[@]}"; do
		local src="" key="" exe got code=0 env=() base
		for e in "${UI[@]}"; do
			key=${e%% *}
			if [ "$key" = "$name" ] || [ "${key#*/}" = "$name" ]; then src=${e#* }; name=$key; break; fi
		done
		[ -n "$src" ] || { echo "blitz: no Blitz script $name"; return 2; }
		base=$(script_of "$name")
		got=$OUT/ui/${name//\//-}.out
		exe=$(exe_of "$src")
		if [ "${built#* $src }" = "$built" ]; then
			exe=$(build_app "$src") || { echo "blitz: FAIL ui $name: $src did not build"; fails=$((fails + 1)); continue; }
			built="$built$src "
		fi
		[ -n "${BLESS:-}" ] && env=(BOINK_BLESS=1)
		# ${a[@]+...}: an empty array under set -u is an error in bash 3.2 (macOS).
		env ${env[@]+"${env[@]}"} BOINK_ACTUAL_DIR="$OUT/ui/actual" timeout 120 "$exe" --boink-check --boink-ui "$base.txt" > "$got" 2> "$got.err" || code=$?
		list+=("$name")
		if [ -n "${BLESS:-}" ]; then
			cp "$got" "$base.expected"
			echo "blitz: wrote $base.expected (exit $code)"
			[ $code -eq 0 ] || { grep FAIL "$got" | head -10; fails=$((fails + 1)); }
		elif [ $code -ne 0 ]; then
			echo "blitz: FAIL ui $name (exit $code)"
			grep -A8 FAIL "$got" | head -24
			tail -5 "$got.err"
			fails=$((fails + 1))
		elif ! diff -u "$base.expected" "$got"; then
			echo "blitz: FAIL ui $name: the output differs from $base.expected (scripts/blitz.sh bless rewrites it)"
			fails=$((fails + 1))
		else
			echo "blitz: pass ui $name ($(grep -c '^> ' "$got") steps, $(grep -c '^  ' "$got") events, $(grep -c '^> expect \(rects\|pixels\)' "$got") goldens)"
			pass=$((pass + 1))
		fi
	done
	echo "blitz: ui $pass passed, $fails failed (of ${#list[@]})"
	[ $fails -eq 0 ]
}

# The read and write sets on the Blitz host (docs/gpu/blitz-design.md 12, "Sets and dev mode"):
# TodoMVC from a template (examples/blitz/todomvc): the app with `ops` (the op list with
# the sets) and a copy whose `main` leaves `ops` out (`Template.lower_checked(view)`, every set
# "all"), both under the debug check with tests/blitz/sets/todomvc.txt. The DOM
# after each step must be the same, the hole calls with the sets fewer; then the mutant
# (tests/blitz/sets/mutant.roc: every hole claims to read only field 0) must fail with a
# broken read set. Then scopes and edits. The label scope probe (tests/blitz/sets/
# labels.scm: op 7 n 1 a plain scope since W1, becdb64) and the item label mutant of the todos
# toggle (W6) run in zig build spec-blitz since SP4c.
sets() {
	local dir=$OUT/sets app=examples/blitz/todomvc/app.roc script=tests/blitz/sets/todomvc.txt fails=0 f exe code
	mkdir -p "$dir"
	# The copy without `ops`, as deep as the app (its relative paths hold).
	local v=$OUT/sets-view
	rm -rf "$v"
	mkdir -p "$v"
	cp examples/blitz/todomvc/TodoMvc.boink "$v/"
	sed 's/^main = App\.{ init!, view, ops }$/main = App.{ init!, view }/' "$app" > "$v/app.roc"
	grep -qx 'main = App.{ init!, view }' "$v/app.roc" || { echo "blitz: FAIL sets: no copy without ops ($app changed)"; return 1; }
	for f in ops view; do
		if [ $f = ops ]; then
			exe=$(build_app "$app") || { echo "blitz: FAIL sets: $app did not build"; return 1; }
		else
			exe=$(build_app "$v/app.roc") || { echo "blitz: FAIL sets: the copy without ops did not build"; return 1; }
		fi
		code=0
		BOINK_ALLOC_TAG=$f BOINK_UI_TRACE="$dir/$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/$f.out" 2> "$dir/$f.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "blitz: FAIL sets: the app $([ $f = ops ] && echo with || echo without) ops (exit $code)"
			grep -A3 FAIL "$dir/$f.out" | head -20
			fails=$((fails + 1))
		fi
	done
	if ! diff <(grep -v '^calls ' "$dir/view.trace") <(grep -v '^calls ' "$dir/ops.trace") > "$dir/dom.diff"; then
		echo "blitz: FAIL sets: the DOM differs with and without ops after a step"
		head -20 "$dir/dom.diff"
		fails=$((fails + 1))
	fi
	local with without steps
	without=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/view.trace")
	with=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/ops.trace")
	steps=$(grep -c '^> ' "$dir/ops.trace")
	if [ "$with" -ge "$without" ]; then
		echo "blitz: FAIL sets: hole calls with the sets ($with) are not below those without ($without)"
		fails=$((fails + 1))
	fi
	echo "blitz: sets: TodoMVC template, $steps steps, the same DOM after each; hole calls without sets $without, with sets $with ($(( (with - without) * 100 / without ))%)"
	# The mutant: next to a copy of the template (a directory as deep as the test's, so
	# its relative paths hold).
	local m=$OUT/sets-mutant
	rm -rf "$m"
	mkdir -p "$m"
	cp examples/blitz/todomvc/TodoMvc.boink tests/blitz/sets/mutant.roc "$m/"
	exe=$(build_app "$m/mutant.roc") || { echo "blitz: FAIL sets: the mutant did not build"; return 1; }
	code=0
	BOINK_ALLOC_TAG=ops timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/mutant.out" 2> "$dir/mutant.err" || code=$?
	if [ $code -ne 0 ] && grep -q 'FAIL check: broken promise: read set' "$dir/mutant.out"; then
		echo "blitz: sets: the mutant with wrong read sets fails: $(grep -m1 'FAIL check: broken promise: read set' "$dir/mutant.out" | sed 's/^FAIL check: //' | cut -c1-150)"
	else
		echo "blitz: FAIL sets: the mutant with wrong read sets was not caught (exit $code)"
		grep FAIL "$dir/mutant.out" | head -5
		fails=$((fails + 1))
	fi
	scopes || fails=$((fails + 1))
	edits || fails=$((fails + 1))
	[ $fails -eq 0 ]
}

# WRITES W2 on the plain platform (docs/gpu/blitz-design.md 12, "W2"): tests/blitz/sets/
# scopes.roc, an L3 view with label scopes (`Html.scope`) and write labels (`.writes`),
# lowered by `Template.lower_checked`, under the debug check with tests/blitz/sets/
# scopes.txt. Gates: the clicks on handlers with `.writes` arrive (the ON op gives the DOM
# the event alone, engine.zig `Native.on`); a task started by such a handler is named by
# the event alone (`[on click]`, engine.zig `runAct`); the same view without labels (the
# bodies of `scope` and `writes` replaced) gives the same DOM after each step with more
# hole calls, in all and in the steps where the Load reply and the Run task write (their
# write set is the label scope of their handler, kept with the task: tasks.rs); the mutant
# whose Load scope misses the `loads` its reply writes fails with a broken read set.
scopes() {
	local dir=$OUT/sets m=$OUT/sets-scopes src=tests/blitz/sets/scopes.roc script=tests/blitz/sets/scopes.txt fails=0 exe code
	mkdir -p "$dir"
	rm -rf "$m"
	mkdir -p "$m"
	# Copies one directory as deep as the test's, so the package paths hold.
	sed -e 's/^scope = |labels, v| Html.scope(labels, v)$/scope = |_labels, v| v/' \
		-e 's/^writes = |a, labels| a.writes(labels)$/writes = |a, _labels| a/' "$src" > "$m/scopes_plain.roc"
	sed -e 's/^				"status loads",$/				"status",/' "$src" > "$m/scopes_mutant.roc"
	if grep -q 'Html.scope(labels' "$m/scopes_plain.roc" || grep -q 'a.writes(labels)' "$m/scopes_plain.roc" || grep -q '^				"status loads",$' "$m/scopes_mutant.roc"; then
		echo "blitz: FAIL sets: the copies of $src were not made ($src changed: update scopes in scripts/blitz.sh)"
		return 1
	fi
	local f
	for f in scopes scopes_plain; do
		if [ $f = scopes ]; then exe=$(build_app "$src"); else exe=$(build_app "$m/$f.roc"); fi || { echo "blitz: FAIL sets: $f did not build"; return 1; }
		code=0
		BOINK_TRACE=1 BOINK_UI_TRACE="$dir/$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/$f.out" 2> "$dir/$f.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "blitz: FAIL sets: $f with $script (exit $code)"
			grep -A3 FAIL "$dir/$f.out" | head -20
			fails=$((fails + 1))
		fi
	done
	if ! grep -q 't1 start \[on click\]$' "$dir/scopes.err"; then
		echo "blitz: FAIL sets: the task of the Load handler is not named by its event alone: $(grep -m1 ' t1 start ' "$dir/scopes.err")"
		fails=$((fails + 1))
	fi
	if ! diff <(grep -v '^calls ' "$dir/scopes_plain.trace") <(grep -v '^calls ' "$dir/scopes.trace") > "$dir/scopes-dom.diff"; then
		echo "blitz: FAIL sets: scopes: the DOM differs with and without labels after a step"
		head -20 "$dir/scopes-dom.diff"
		fails=$((fails + 1))
	fi
	local with without rwith rwithout
	without=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/scopes_plain.trace")
	with=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/scopes.trace")
	# The `until` steps: the refreshes after the replies and the task's writes.
	rwithout=$(awk '/^> /{u = ($2 == "until")} /^calls /{if (u) s+=$2} END{print s+0}' "$dir/scopes_plain.trace")
	rwith=$(awk '/^> /{u = ($2 == "until")} /^calls /{if (u) s+=$2} END{print s+0}' "$dir/scopes.trace")
	if [ "$with" -ge "$without" ] || [ "$rwith" -ge "$rwithout" ]; then
		echo "blitz: FAIL sets: scopes: hole calls with labels ($with; replies and task writes $rwith) are not below those without ($without; $rwithout)"
		fails=$((fails + 1))
	fi
	echo "blitz: sets: scopes (L3, WRITES W2), $(grep -c '^> ' "$dir/scopes.trace") steps: hole calls without labels $without, with labels $with; in the reply and task write steps $rwithout -> $rwith; $(grep -m1 'labels:' "$dir/scopes.out" | sed 's/^ *//')"
	exe=$(build_app "$m/scopes_mutant.roc") || { echo "blitz: FAIL sets: scopes_mutant did not build"; return 1; }
	code=0
	timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/scopes_mutant.out" 2> "$dir/scopes_mutant.err" || code=$?
	if [ $code -ne 0 ] && grep -q 'FAIL check: broken promise: read set: after the "task write"' "$dir/scopes_mutant.out"; then
		echo "blitz: sets: the scopes mutant (a reply writes outside its scope's labels) fails: $(grep -m1 'FAIL check: broken promise: read set' "$dir/scopes_mutant.out" | sed 's/^FAIL check: //' | cut -c1-150)"
	else
		echo "blitz: FAIL sets: the scopes mutant (a reply writes outside its scope's labels) was not caught (exit $code)"
		grep FAIL "$dir/scopes_mutant.out" | head -5
		fails=$((fails + 1))
	fi
	[ $fails -eq 0 ]
}

# Edit reports on the Blitz host (WRITES W5, docs/gpu/blitz-design.md 12, "Q9"):
# tests/blitz/sets/edits.roc with tests/blitz/sets/edits.txt under the debug check on
# the plain platform. A handler's `Ctx.edit!` (say! kind 10) reaches the engine through
# `Host.edit!` and `roc_edit` (hosted.rs) during the act, so the refresh applies the
# report: the script's `expect delta` lines bound the hole and keys calls of the applied
# steps, and its `allocs` lines the Roc allocations of swap, remove and append
# (tests/blitz/alloc_limits.txt). Then the same app with `rows` named without `=`
# (no report applies) runs the script without its `expect delta` lines, allocations
# recorded, not checked: the DOM after each step must be the same; per step, the applied
# reports call fewer holes, and the report past the end (`past`) and `twostep` (an
# append, then a removal that does not fit) as many: a report after a mount reconciles in
# full before any report applies (ED1), so the append makes no range keys call. Last the mutant platform whose `say!` drops kind 10 (the wiring removed,
# $PF/edits_mutant.roc, gitignored) must fail the script on its `expect delta` lines.
edits() {
	local dir=$OUT/edits m=$OUT/sets-edits src=tests/blitz/sets/edits.roc script=tests/blitz/sets/edits.txt fails=0 exe code
	rm -rf "$dir" "$m"
	mkdir -p "$dir" "$m"
	# Copies one directory as deep as the test's, so the package paths hold.
	sed -e 's/\.writes("=rows/.writes("rows/' "$src" > "$m/edits_plain.roc"
	cp "$src" "$m/edits_mutant.roc"
	sed -e '/^expect delta /d' "$script" > "$dir/plain.txt"
	if grep -q '"=rows' "$m/edits_plain.roc" || ! grep -q '"rows' "$m/edits_plain.roc"; then
		echo "blitz: FAIL edits: the copy without reports was not made ($src changed: update edits in scripts/blitz.sh)"
		return 1
	fi
	exe=$(build_app "$src") || { echo "blitz: FAIL edits: $src did not build"; return 1; }
	code=0
	BOINK_ALLOC_TAG=reports BOINK_UI_TRACE="$dir/reports.trace" timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/reports.out" 2> "$dir/reports.err" || code=$?
	if [ $code -ne 0 ]; then
		echo "blitz: FAIL edits: $src with $script (exit $code)"
		grep -A3 FAIL "$dir/reports.out" | cut -c1-200 | head -20
		fails=$((fails + 1))
	fi
	exe=$(build_app "$m/edits_plain.roc") || { echo "blitz: FAIL edits: the copy without reports did not build"; return 1; }
	code=0
	ALLOC_RECORD=1 BOINK_ALLOC_LIMITS=tests/blitz/alloc_limits.txt BOINK_ALLOC_TAG=plain BOINK_UI_TRACE="$dir/plain.trace" timeout 120 "$exe" --boink-check --boink-ui "$dir/plain.txt" > "$dir/plain.out" 2> "$dir/plain.err" || code=$?
	if [ $code -ne 0 ]; then
		echo "blitz: FAIL edits: the copy without reports (exit $code)"
		grep -A3 FAIL "$dir/plain.out" | cut -c1-200 | head -20
		fails=$((fails + 1))
	fi
	# The steps and DOM of both, without the `expect delta` steps the copy does not run.
	local canon
	canon() { awk '/^> /{skip = ($2 == "expect" && $3 == "delta")} !skip && !/^calls /' "$1"; }
	if ! diff <(canon "$dir/plain.trace") <(canon "$dir/reports.trace") > "$dir/dom.diff"; then
		echo "blitz: FAIL edits: the DOM differs with and without reports after a step"
		cut -c1-200 "$dir/dom.diff" | head -20
		fails=$((fails + 1))
	fi
	# The calls of each click step, in order: "STEP CALLS" (the traces have the same steps).
	local per
	per() { awk '/^> /{s = substr($0, 3)} /^calls /{if (s ~ /^click #/) print substr(s, 8), $2}' "$1"; }
	local line bad=0 summary=""
	while read -r step with without; do
		# Up to the plain write (`reset`): the steps after it run on 3 rows or none.
		[ "$step" = reset ] && break
		case $step in
		past) [ "$with" -eq "$without" ] || { echo "blitz: FAIL edits: $step (a report that does not fit) made $with calls, $without without reports"; bad=1; } ;;
		twostep) [ "$with" -eq "$without" ] || { echo "blitz: FAIL edits: $step (an append, then a report that does not fit: no range keys call, ED1) made $with calls, $without without reports"; bad=1; } ;;
		*) [ "$with" -lt "$without" ] || { echo "blitz: FAIL edits: $step made $with calls with its report, $without without"; bad=1; } ;;
		esac
		summary+=" $step $without->$with,"
	done < <(paste -d ' ' <(per "$dir/reports.trace") <(per "$dir/plain.trace" | cut -d ' ' -f 2))
	[ $bad -eq 0 ] || fails=$((fails + 1))
	echo "blitz: edits (WRITES W5), $(grep -c '^> ' "$dir/reports.trace") steps, the same DOM without reports; hole and keys calls per click without -> with reports:${summary%,}"
	local k a b
	for k in swap remove append; do
		a=$(sed -n "s#^alloc-limit plain/.*\.$k \([0-9]*\) \([0-9]*\)\$#\1 calls, \2 bytes#p" "$dir/plain.err")
		b=$(sed -n "s#^\[alloc\] reports/sets/edits\.$k: \([0-9]*\) calls, \([0-9]*\) bytes.*#\1 calls, \2 bytes#p" "$dir/reports.err")
		echo "blitz: edits: Roc allocations of $k without -> with its report: $a -> $b"
	done
	# The mutant platform: kind 10 does not reach the host.
	python3 -I - "$PF/main.roc" "$PF/edits_mutant.roc" <<-'PY' || return 1
		import sys
		s = open(sys.argv[1]).read()
		old = "\t\t\t10 => Host.edit!(a, b)\n"
		if s.count(old) != 1:
		    sys.exit("blitz: FAIL edits: main.roc changed: update the mutant in scripts/blitz.sh")
		open(sys.argv[2], "w").write("# Generated by scripts/blitz.sh edits: say! kind 10 dropped (a mutant).\n" + s.replace(old, "\t\t\t10 => {}\n"))
	PY
	exe=$OUT/bin/edits_mutant
	rm -f "$exe"
	scripts/roc-ok.sh "$ROC" build $ROC_LOWER --replace-dep ./platforms/blitz/main.roc ./platforms/blitz/edits_mutant.roc --output="$exe" "$m/edits_mutant.roc" > "$dir/mutant-build.log" 2>&1 || { cat "$dir/mutant-build.log"; echo "blitz: FAIL edits: the mutant did not build"; return 1; }
	code=0
	BOINK_ALLOC_TAG=reports timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/mutant.out" 2> "$dir/mutant.err" || code=$?
	if [ $code -ne 0 ] && grep -q '^FAIL check: broken promise: read set' "$dir/mutant.out"; then
		echo "blitz: edits: the mutant without kind 10 fails ($(grep -c '^FAIL' "$dir/mutant.out") failures; the rows stay as they were, as the handlers promise reports): $(grep -m1 '^FAIL check: broken promise' "$dir/mutant.out" | sed 's/^FAIL check: //' | cut -c1-140)"
	else
		echo "blitz: FAIL edits: the mutant without kind 10 was not caught (exit $code)"
		grep FAIL "$dir/mutant.out" | cut -c1-200 | head -5
		fails=$((fails + 1))
	fi
	[ $fails -eq 0 ]
}

# The allocation gate on the Blitz host (docs/TEMPLATES_DESIGN.md 12.3; docs/gpu/blitz-design.md
# 12, "Allocation gate, patch tests, SDK ops flavor, dev quit file"). The harness line
# `allocs NAME` checks the Roc allocation calls and requested bytes of the last update
# against tests/blitz/alloc_limits.txt: the `(host allocs NAME)` lines of the specs of
# ALLOC_SPECS on the Blitz spec driver (zig build spec-blitz; spec-blitz-mutants shows that a
# mutant of examples/blitz/todos_l3/todos.roc with one more copy per update fails on its limits;
# SP4c) and the `allocs` lines of the sets' scripts (sets). This sub-command runs them with
# ALLOC_RECORD=1 and prints the measured lines (`alloc-limit KEY CALLS BYTES`).
ALLOC_SPECS=(tests/blitz/m3/todos.scm tests/blitz/m5/biglist.scm tests/blitz/perf/keys.scm)
allocs() {
	ALLOC_RECORD=1 SPECS="${ALLOC_SPECS[*]}" scripts/spec-driver.sh blitz "$ROC" tools/zig/zig > "$OUT/allocs-record-specs.log" 2>&1 || echo "blitz: allocs: the specs failed (see $OUT/allocs-record-specs.log)" >&2
	ALLOC_RECORD=1 sets > "$OUT/allocs-record-sets.log" 2>&1 || echo "blitz: allocs: sets failed (see $OUT/allocs-record-sets.log)" >&2
	grep -h '^alloc-limit ' "$ROOT"/.tmp/spec-blitz/out/tests_blitz_*/*.err
	grep -h '^alloc-limit ' "$OUT/sets/ops.err" "$OUT/sets/view.err" "$OUT/edits/reports.err"
	return 0
}

# Dev mode level 1 on the Blitz host (docs/gpu/blitz-design.md 12, "Sets and dev mode";
# host/src/dev.rs), headless on the windows example (tests/blitz/dev): the state round
# trip (state-save.txt writes the file, state-load.txt finds both windows at those sizes,
# and fails without the file), SIGTERM during a `wait` (exit 0, the state written through
# the normal shutdown), the error overlay over every window (overlay.txt), then the loop of
# `boink dev` imitated (tests/blitz/dev/run.sh --selftest).
dev_test() {
	local dir=$OUT/dev exe code fails=0 state t
	exe=$(BOINK_DEV=1 build_app examples/blitz/windows_l3/windows.roc) || { echo "blitz: FAIL dev: the dev build of the windows example failed"; return 1; }
	rm -rf "$dir"
	mkdir -p "$dir"
	state=$dir/app/.boink/windows/dev-state
	run_dev() { # name state [env...]: the script tests/blitz/dev/NAME.txt; sets code
		local name=$1 st=$2
		shift 2
		code=0
		env BOINK_DEV_STATE="$st" "$@" timeout 60 "$exe" --boink-check --boink-ui "tests/blitz/dev/$name.txt" > "$dir/$name.out" 2> "$dir/$name.err" || code=$?
	}
	run_dev state-save "$state"
	if [ $code -ne 0 ] || ! grep -qx 'window main_window - - 500 400' "$state" || ! grep -qx 'window prefs - - 350 260' "$state"; then
		echo "blitz: FAIL dev state-save (exit $code)"; grep -A3 FAIL "$dir/state-save.out" | head; cat "$state" 2> /dev/null; fails=$((fails + 1))
	fi
	run_dev state-load "$state"
	if [ $code -ne 0 ]; then echo "blitz: FAIL dev state-load (exit $code)"; grep -A3 FAIL "$dir/state-load.out" | head; fails=$((fails + 1)); fi
	# Without the state the windows have their first sizes: the script must fail.
	run_dev state-load "$dir/none/dev-state"
	if [ $code -eq 0 ]; then echo "blitz: FAIL dev: state-load passes without a state file"; fails=$((fails + 1)); fi
	run_dev overlay "$dir/overlay/dev-state"
	if [ $code -ne 0 ]; then echo "blitz: FAIL dev overlay (exit $code)"; grep -A3 FAIL "$dir/overlay.out" | head; fails=$((fails + 1)); fi
	# SIGTERM once the size step ran: the `wait 60000` stops, exit 0, the state written.
	local st=$dir/term/dev-state pid t0
	mkdir -p "$dir/term"
	t0=$(date +%s)
	BOINK_DEV_STATE="$st" timeout 90 "$exe" --boink-check --boink-ui tests/blitz/dev/sigterm.txt > "$dir/sigterm.out" 2> "$dir/sigterm.err" &
	pid=$!
	t=0
	while ! grep -q '^> size 520 410' "$dir/sigterm.out" 2> /dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	sleep 0.3
	# To the app, not to `timeout` around it (which exits with the app's status).
	kill -TERM "$(pgrep -P "$pid" | head -1)" 2> /dev/null || true
	code=0
	wait "$pid" || code=$?
	t=$(($(date +%s) - t0))
	if [ $code -ne 0 ] || [ $t -ge 50 ] || ! grep -q '^> SIGTERM: dev state written' "$dir/sigterm.out" || ! grep -qx 'window main_window - - 520 410' "$st" 2> /dev/null; then
		echo "blitz: FAIL dev sigterm (exit $code after $t s)"; tail -5 "$dir/sigterm.out"; tail -5 "$dir/sigterm.err"; fails=$((fails + 1))
	fi
	# The quit file (the fallback for Windows, which has no SIGTERM): dev-state.quit next to
	# the state file ends the app as SIGTERM does, and the host deletes it once the state is
	# written. A stale one at the start is deleted and ignored.
	local qs=$dir/quit/dev-state tq
	mkdir -p "$dir/quit"
	echo stale > "$qs.quit"
	t0=$(date +%s)
	BOINK_DEV_STATE="$qs" timeout 90 "$exe" --boink-check --boink-ui tests/blitz/dev/sigterm.txt > "$dir/quit.out" 2> "$dir/quit.err" &
	pid=$!
	t=0
	while ! grep -q '^> size 520 410' "$dir/quit.out" 2> /dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	sleep 0.3
	if [ -e "$qs.quit" ]; then echo "blitz: FAIL dev quit: the stale quit file was not removed at the start"; fails=$((fails + 1)); fi
	: > "$qs.quit"
	code=0
	wait "$pid" || code=$?
	tq=$(($(date +%s) - t0))
	if [ $code -ne 0 ] || [ $tq -ge 50 ] || ! grep -q '^> quit file: dev state written' "$dir/quit.out" || ! grep -qx 'window main_window - - 520 410' "$qs" 2> /dev/null || [ -e "$qs.quit" ]; then
		echo "blitz: FAIL dev quit file (exit $code after $tq s)"; tail -5 "$dir/quit.out"; tail -5 "$dir/quit.err"; ls -l "$dir/quit"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] && echo "blitz: dev: state round trip, SIGTERM (exit 0 after ${t} s, state written), the quit file (exit 0 after ${tq} s, state written, file removed), error overlay: pass"
	bash tests/blitz/dev/run.sh --selftest > "$dir/selftest.log" 2>&1 || { echo "blitz: FAIL dev: the boink dev loop (tests/blitz/dev/run.sh --selftest)"; tail -30 "$dir/selftest.log"; fails=$((fails + 1)); }
	[ $fails -eq 0 ] && tail -1 "$dir/selftest.log"
	keep_test || fails=$((fails + 1))
	specs_test || fails=$((fails + 1))
	[ $fails -eq 0 ]
}

# Dev mode level 2 on the Blitz host (docs/gpu/blitz-design.md 12, D3; host/src/dev.rs, the
# engine's devSwap): new markup with no build, from `dev-specs` next to the state file.
# boink's half is not there yet, so the files come from tests/blitz/dev/specs.zig (boink's
# own markup.zig: split, compare, encode) on `boink emit` of an edited template.
# specs_app DIR: a copy of examples/blitz/todomvc in DIR (4 levels below the
# repository), its dev build (BOINK_DEV=1: `dev: {}` in its `App.{ ... }`, so it calls
# `Host.dev!` and links level 2), and three edits made into dev-specs files:
# DIR/specs1 (the h1 text "my todos"), DIR/same (the h1 text "MY todos": the length of
# specs1) and DIR/specs2 (only the header's class "header big"), all for build 1;
# DIR/stale is specs1 for build 9; DIR/misplaced (XS1d: the h1 made `<p><p>my todos</p></p>`,
# markup an HTML parser moves) for build 1. Prints the binary.
specs_app() { # dir [keep]
	local d=$1 tool=$OUT/dev-specs-tool/bin/specs-tool b exe e
	rm -rf "$d"
	mkdir -p "$d/app" "$d/e1" "$d/e2" "$d/e3" "$d/e4" "$OUT/dev-specs-tool"
	cp examples/blitz/todomvc/TodoMvc.boink "$d/app/"
	sed -e 's#"\.\./\.\./\.\./#"../../../../#g' examples/blitz/todomvc/app.roc > "$d/app/app.roc"
	if [ "${2:-}" = keep ]; then
		sed 's/^main = App\.{ init!, view, ops }$/main = App.{ init!, view, ops, keep }/' "$d/app/app.roc" > "$d/app.roc.tmp" && mv "$d/app.roc.tmp" "$d/app/app.roc"
		grep -qx 'main = App.{ init!, view, ops, keep }' "$d/app/app.roc" || { echo "blitz: FAIL dev specs: the copy has no keep (examples/blitz/todomvc/app.roc changed)" >&2; return 1; }
		printf '%s\n' '' 'keep : Ctx.Keep(Model)' \
			'keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }' >> "$d/app/app.roc"
	fi
	sed 's#<h1>todos</h1>#<h1>my todos</h1>#' "$d/app/TodoMvc.boink" > "$d/e1/TodoMvc.boink"
	sed 's#<header class="header">#<header class="header big">#' "$d/app/TodoMvc.boink" > "$d/e2/TodoMvc.boink"
	sed 's#<h1>todos</h1>#<h1>MY todos</h1>#' "$d/app/TodoMvc.boink" > "$d/e3/TodoMvc.boink"
	sed 's#<h1>todos</h1>#<p><p>my todos</p></p>#' "$d/app/TodoMvc.boink" > "$d/e4/TodoMvc.boink"
	for e in e1 e2 e3 e4; do cmp -s "$d/app/TodoMvc.boink" "$d/$e/TodoMvc.boink" && { echo "blitz: FAIL dev specs: edit $e was not made (TodoMvc.boink changed)" >&2; return 1; }; done
	exe=$(BOINK_DEV=1 build_app "$d/app/app.roc") || { echo "blitz: FAIL dev specs: the dev build of the TodoMVC copy failed" >&2; return 1; }
	grep -q 'dev: {}' "$d/app/.boink/app/app.roc" || { echo "blitz: FAIL dev specs: the copy of $d/app/app.roc has no \`dev: {}\`" >&2; return 1; }
	# markup.zig imports boink's modules (the frontend schemas): zig/boink/build.zig wires them.
	ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global-cache" tools/zig/zig build specs-tool --build-file "$ROOT/zig/boink/build.zig" \
		--prefix "$OUT/dev-specs-tool" --cache-dir "$OUT/zig-cache" >&2 || return 1
	b=$(boink_bin) || return 1
	for e in e1 e2 e3 e4; do "$b" emit "$d/$e/TodoMvc.boink" > "$d/$e/TodoMvc.roc" || return 1; done
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e1/TodoMvc.roc" 1 1 "$d/specs1" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e2/TodoMvc.roc" 1 2 "$d/specs2" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e1/TodoMvc.roc" 9 3 "$d/stale" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e3/TodoMvc.roc" 1 4 "$d/same" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e4/TodoMvc.roc" 1 1 "$d/misplaced" >&2 || return 1
	[ "$(stat -c %s "$d/same")" = "$(stat -c %s "$d/specs1")" ] || { echo "blitz: FAIL dev specs: same and specs1 differ in length" >&2; return 1; }
	echo "$exe"
}

# Headless (tests/blitz/dev/specs.txt): two swaps in a row, the second not built on the
# first, the todos typed before kept and their handlers working; a file for another build
# changes nothing; the exit checks (no live Roc allocation, no engine heap) hold. Between
# them, `same` is written over specs1 in place with its mtime put back: the same stamp
# (mtime, inode, length), so only its seq tells the host that it changed (D3c).
specs_test() {
	local d=$OUT/dev-specs exe pid code=0 m t st
	exe=$(specs_app "$d") || return 1
	st=$d/app/.boink/app/dev-state
	mkdir -p "$(dirname "$st")"
	BOINK_DEV_STATE="$st" BOINK_DEV_BUILD=1 timeout 120 "$exe" --boink-check --boink-ui tests/blitz/dev/specs.txt > "$d/out" 2> "$d/err" &
	pid=$!
	for m in specs1 same specs2 stale; do
		t=0
		while ! grep -q "^> mark $m" "$d/out" 2> /dev/null && kill -0 "$pid" 2> /dev/null && [ $t -lt 600 ]; do sleep 0.1; t=$((t + 1)); done
		if [ $m = same ]; then
			python3 -I - "$(dirname "$st")/dev-specs" "$d/same" <<-'PY' || { echo "blitz: FAIL dev specs: the same-stamp write"; kill "$pid" 2> /dev/null; }
				import os, sys
				p, src = sys.argv[1:]
				a, data = os.stat(p), open(src, "rb").read()
				assert len(data) == a.st_size, "not the same length"
				with open(p, "r+b") as f:
				    f.write(data)
				os.utime(p, ns=(a.st_atime_ns, a.st_mtime_ns))
				b = os.stat(p)
				assert (a.st_mtime_ns, a.st_ino, a.st_size) == (b.st_mtime_ns, b.st_ino, b.st_size), "the stamp changed"
			PY
			continue
		fi
		cp "$d/$m" "$(dirname "$st")/dev-specs.tmp"
		mv "$(dirname "$st")/dev-specs.tmp" "$(dirname "$st")/dev-specs"
	done
	wait "$pid" || code=$?
	if [ $code -ne 0 ] || ! grep -q '\[host\] dev: markup 1 swapped' "$d/err" || ! grep -q '\[host\] dev: markup 4 swapped' "$d/err" || ! grep -q '\[host\] dev: markup 2 swapped' "$d/err" \
		|| ! grep -q '\[host\] dev: markup 3 is for build 9, this app is build 1: ignored' "$d/err" || grep -q '^FAIL' "$d/out"; then
		echo "blitz: FAIL dev specs (exit $code)"; grep -B2 -A3 FAIL "$d/out" | head -20; grep '\[host\] dev:' "$d/err"; return 1
	fi
	echo "blitz: dev specs: three markup swaps with no build (h1 text; h1 text again with the same file stamp, seen by its seq; the header class against the build's spec), 3 todos kept with their handlers, another build's file ignored, $(grep -o 'markup 1 swapped ([0-9]* ops) in [0-9]* us' "$d/err")"
	misplaced_swap "$exe" "$d"
}

# XS1d: a level-2 swap whose new template has markup an HTML parser moves (DIR/misplaced of
# specs_app), on the app EXE of specs_app in DIR: the file is in place before the start, so
# the first poll swaps it (no waiting loop). The host builds the swapped template with its
# one reader (host/src/fragment.rs), so the header keeps the view's nesting and the input
# after it its refs (tests/blitz/dev/misplaced.txt; the render law is off after a swap, so
# only this script sees a mis-bind).
misplaced_swap() { # exe dir
	local exe=$1 d=$2 code=0
	rm -rf "$d/misplaced-run"
	mkdir -p "$d/misplaced-run"
	cp "$d/misplaced" "$d/misplaced-run/dev-specs"
	BOINK_DEV_STATE="$d/misplaced-run/dev-state" BOINK_DEV_BUILD=1 timeout 60 "$exe" --boink-check --boink-ui tests/blitz/dev/misplaced.txt > "$d/misplaced.out" 2> "$d/misplaced.err" || code=$?
	if [ $code -ne 0 ] || ! grep -q '\[host\] dev: markup 1 swapped' "$d/misplaced.err" || grep -q '^FAIL' "$d/misplaced.out"; then
		echo "blitz: FAIL dev misplaced swap (exit $code)"; grep -B2 -A3 FAIL "$d/misplaced.out" | head -20; grep -E '\[host\] dev:|FATAL|panicked' "$d/misplaced.err" | head; return 1
	fi
	echo "blitz: dev misplaced swap: <p><p>my todos</p></p> swapped in, the header has one p, the input after it keeps its value hole and handler, $(grep -o 'markup 1 swapped ([0-9]* ops) in [0-9]* us' "$d/misplaced.err")"
}

# In a real window (dev --window): the window loop takes both swaps and the stale file, an
# idle dev window asks for no frame while it polls dev-specs, and SIGTERM after the swaps
# writes the window's place and the model (a dev build with `keep`). Prints the save-to-paint time
# of each swap (the host's `painted` line: from the mtime of dev-specs to the frame).
specs_window() {
	local d=$OUT/dev-specs-window exe st pid code t fails=0
	exe=$(specs_app "$d" keep) || return 1
	st=$d/dev-state
	code=0
	BOINK_DEV_STATE="$st" BOINK_DEV_BUILD=1 timeout 60 "$exe" 2 --boink-check --boink-exit-after 1500 > "$d/idle.log" 2>&1 || code=$?
	if [ $code -ne 0 ] || ! grep -qE 'idle 1500 ms after the first frame: .*, 0 by the host' "$d/idle.log"; then
		echo "blitz: FAIL dev specs window: an idle dev window (exit $code)"; grep '\[host\] window\|dev:' "$d/idle.log"; fails=$((fails + 1))
	fi
	printf '%s\n' 'window main - - 430 520' > "$st"
	BOINK_DEV_STATE="$st" BOINK_DEV_BUILD=1 timeout 60 "$exe" 2 --boink-check > "$d/run.log" 2>&1 &
	pid=$!
	t=0
	while ! grep -q 'first frame' "$d/run.log" 2> /dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	for m in 1:specs1 2:specs2 3:stale; do
		cp "$d/${m#*:}" "$d/dev-specs.tmp"
		mv "$d/dev-specs.tmp" "$d/dev-specs"
		t=0
		while ! grep -q "dev: markup ${m%%:*} " "$d/run.log" 2> /dev/null && [ $t -lt 100 ]; do sleep 0.1; t=$((t + 1)); done
	done
	sleep 0.3
	kill -TERM "$(pgrep -P "$pid" | head -1)" 2> /dev/null || true
	code=0
	wait "$pid" || code=$?
	if [ $code -ne 0 ] || ! grep -q 'dev: markup 1 swapped' "$d/run.log" || ! grep -q 'dev: markup 2 swapped' "$d/run.log" || ! grep -q 'dev: markup 3 is for build 9' "$d/run.log" \
		|| grep -q '\[host\] check:\|live Roc allocations at exit' "$d/run.log" || ! grep -qE '^window main [-0-9.]+ [-0-9.]+ 430 520$' "$st" || ! grep -q '"title":"todo 1"' "$st.model" 2> /dev/null \
		|| ! grep -q 'dev: markup 1 painted' "$d/run.log" || ! grep -q 'dev: markup 2 painted' "$d/run.log"; then
		echo "blitz: FAIL dev specs window (exit $code)"; grep '\[host\] dev:\|check:\|live\|FAIL' "$d/run.log"; cat "$st" 2> /dev/null; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] && echo "blitz: dev specs window: no host frame while idle and polling, two swaps and a stale file in the window loop (save to paint: $(grep -o 'markup [0-9]* painted [0-9.]* ms' "$d/run.log" | sed 's/ painted / /' | paste -sd, - | sed 's/,/, /g')), then SIGTERM wrote 430x520 and the model"
	[ $fails -eq 0 ]
}

# Dev mode level 3 on the Blitz host (docs/DEV-MODEL-KEEP.md, D4a and D4c; docs/gpu/
# blitz-design.md 12, "Dev mode level 3"), headless (tests/blitz/dev/keep-*.txt):
# - todos (examples/blitz/todos_l3/todos.roc, which gives `keep`; its dev build): keep-save.txt writes the model
#   (dev-state.model, `model N` in the state file), keep-load.txt finds it after `init!`
#   (and fails without the file); a copy whose Model renames `draft` to `entry` starts
#   fresh with the reason on stderr and the notice over the window (keep-fresh.txt);
# - todos' production build (no `dev`): no dev mode, a model file there is not read and
#   nothing is written;
# - init!'s tasks (tests/blitz/dev/keep_init.roc): their writes reach the kept model;
# - TodoMVC (a copy of examples/blitz/todomvc with `keep`, its dev build by boink):
#   its model through roc_keep_save and roc_keep_load;
# - D4c-1 (tests/blitz/dev/keep_crash.roc): a `keep.save` that crashes still writes the
#   state file and exits 0; a `keep.load` that crashes or overflows its stack starts fresh;
# then the loop of `boink dev` imitated on todos (tests/blitz/dev/run.sh --selftest-keep),
# with SIGTERM and with the quit file, and the template TodoMVC through `boink dev
# --host=blitz` (--selftest-keep-tpl, D4e). The builds with `keep` are dev builds
# (BOINK_DEV=1), as a production build reads no `keep`: todos, a production build, says
# "no keep" too. Every run is under --boink-check: the render law, the
# exit check of live Roc allocations and the engine's heap.
keep_test() {
	local dir=$OUT/dev-keep exe code fails=0 st n
	rm -rf "$dir"
	mkdir -p "$dir"
	run_keep() { # exe script state: tests/blitz/dev/SCRIPT.txt; sets code
		code=0
		BOINK_DEV_STATE="$3" timeout 60 "$1" --boink-check --boink-ui "tests/blitz/dev/$2.txt" > "$dir/$2.out" 2> "$dir/$2.err" || code=$?
	}
	keep_fail() { # message: the last run's FAIL lines follow
		echo "blitz: FAIL dev keep: $1"
		grep -h -A3 FAIL "$dir/$2.out" 2> /dev/null | head -8
		grep -h '\[host\] dev:\|live\|exit check' "$dir/$2.err" 2> /dev/null | head -8
		fails=$((fails + 1))
	}
	# 0. A production build of todos (it gives `keep`) has no dev mode: with BOINK_DEV_STATE
	# set and a model file there, nothing is loaded, said or written.
	exe=$(build_app examples/blitz/todos_l3/todos.roc) || { echo "blitz: FAIL dev keep: todos did not build"; return 1; }
	mkdir -p "$dir/prod"
	printf '%s\n' 'model 2' > "$dir/prod/dev-state"
	printf '{}' > "$dir/prod/dev-state.model"
	code=0
	BOINK_DEV_STATE="$dir/prod/dev-state" timeout 60 "$exe" --boink-check --boink-ui tests/blitz/dev/keep-save.txt > "$dir/prod.out" 2> "$dir/prod.err" || code=$?
	if grep -q '\[host\] dev:' "$dir/prod.err" || ! grep -q 'FAIL dev save: BOINK_DEV_STATE is not set' "$dir/prod.out" || [ "$(cat "$dir/prod/dev-state")" != 'model 2' ]; then
		echo "blitz: FAIL dev keep: the production build of todos ran dev mode (exit $code)"; grep '\[host\] dev:' "$dir/prod.err"; ls "$dir/prod"; fails=$((fails + 1))
	fi
	# 1. todos: save, then load (the dev build).
	local BOINK_DEV=1
	export BOINK_DEV
	exe=$(build_app examples/blitz/todos_l3/todos.roc) || { echo "blitz: FAIL dev keep: the dev build of todos failed"; return 1; }
	st=$dir/todos/dev-state
	run_keep "$exe" keep-save "$st"
	n=$(wc -c < "$st.model" 2> /dev/null | tr -d ' ')
	if [ $code -ne 0 ] || [ -z "$n" ] || ! grep -qx "model $n" "$st" || ! grep -q '"title":"bread"' "$st.model" || ! grep -q "dev: wrote .*dev-state.model ($n bytes)" "$dir/keep-save.err"; then
		keep_fail "keep-save (exit $code; model file ${n:-missing})" keep-save
	fi
	run_keep "$exe" keep-load "$st"
	if [ $code -ne 0 ] || ! grep -q "^\[host\] dev: model kept ($n bytes)$" "$dir/keep-load.err"; then keep_fail "keep-load (exit $code)" keep-load; fi
	# Without the model file the same state is a fresh start: keep-load.txt must fail.
	mkdir -p "$dir/none"
	grep -v '^model ' "$st" > "$dir/none/dev-state"
	run_keep "$exe" keep-load "$dir/none/dev-state"
	if [ $code -eq 0 ] || grep -q 'model kept\|model not kept' "$dir/keep-load.err"; then keep_fail "keep-load passes without a model file" keep-load; fi
	# 2. The field rename: a copy one directory deeper, `draft` renamed `entry`.
	local r=$dir/rename
	mkdir -p "$r/app"
	sed -e 's#"\.\./\.\./\.\./#"../../../../../#g' -e 's/draft/entry/g' examples/blitz/todos_l3/todos.roc > "$r/app/todos_entry.roc"
	cp examples/blitz/todos_l3/tw.css "$r/app/"
	grep -q 'entry : Str' "$r/app/todos_entry.roc" || { echo "blitz: FAIL dev keep: the rename was not made (examples/blitz/todos_l3/todos.roc changed)"; return 1; }
	exe=$(build_app "$r/app/todos_entry.roc") || { echo "blitz: FAIL dev keep: the renamed todos did not build"; return 1; }
	mkdir -p "$r/state"
	cp "$st" "$st.model" "$r/state/"
	run_keep "$exe" keep-fresh "$r/state/dev-state"
	if [ $code -ne 0 ] || ! grep -q '^\[host\] dev: model not kept: .*entry' "$dir/keep-fresh.err" || ! grep -q 'dev: notice shown' "$dir/keep-fresh.err" || ! grep -q 'dev: notice removed' "$dir/keep-fresh.err"; then
		keep_fail "keep-fresh after the field rename (exit $code)" keep-fresh
	fi
	local why
	why=$(grep -m1 'model not kept' "$dir/keep-fresh.err" | sed 's/^\[host\] dev: //')
	# 4. init!'s tasks write to the kept model.
	exe=$(build_app tests/blitz/dev/keep_init.roc) || { echo "blitz: FAIL dev keep: keep_init did not build"; return 1; }
	run_keep "$exe" keep-init-save "$dir/init/dev-state"
	[ $code -eq 0 ] && [ -s "$dir/init/dev-state.model" ] || keep_fail "keep-init-save (exit $code)" keep-init-save
	run_keep "$exe" keep-init-load "$dir/init/dev-state"
	[ $code -eq 0 ] && grep -q 'dev: model kept' "$dir/keep-init-load.err" || keep_fail "keep-init-load (exit $code)" keep-init-load
	# 5. TodoMVC from its template with `keep`: a copy one directory deeper, its dev build.
	local t=$dir/todomvc_keep
	mkdir -p "$t"
	cp examples/blitz/todomvc/TodoMvc.boink "$t/"
	sed -e 's#"\.\./\.\./\.\./#"../../../../#g' -e 's/^main = App\.{ init!, view, ops }$/main = App.{ init!, view, ops, keep }/' examples/blitz/todomvc/app.roc > "$t/app.roc"
	printf '%s\n' '' '# Dev mode level 3 (scripts/blitz.sh dev): the derived JSON codec.' \
		'keep : Ctx.Keep(Model)' \
		'keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }' >> "$t/app.roc"
	grep -qx 'main = App.{ init!, view, ops, keep }' "$t/app.roc" || { echo "blitz: FAIL dev keep: the TodoMVC copy has no keep (examples/blitz/todomvc/app.roc changed)"; return 1; }
	exe=$(build_app "$t/app.roc") || { echo "blitz: FAIL dev keep: the TodoMVC copy did not build"; return 1; }
	run_keep "$exe" keep-todomvc-save "$dir/todomvc/dev-state"
	[ $code -eq 0 ] && grep -q '"filter":"active"' "$dir/todomvc/dev-state.model" 2> /dev/null || keep_fail "keep-todomvc-save (exit $code)" keep-todomvc-save
	run_keep "$exe" keep-todomvc-load "$dir/todomvc/dev-state"
	[ $code -eq 0 ] && grep -q 'dev: model kept' "$dir/keep-todomvc-load.err" || keep_fail "keep-todomvc-load (exit $code)" keep-todomvc-load
	# 6. D4c-1: a crash in keep.save or keep.load (tests/blitz/dev/keep_crash.roc) runs on a
	# fiber and does not end the app: the save's state file is still written (no model) and
	# the app exits 0; a load that crashes (or overflows its stack) gives a fresh start.
	exe=$(build_app tests/blitz/dev/keep_crash.roc) || { echo "blitz: FAIL dev keep: keep_crash did not build"; return 1; }
	local c=$dir/crash
	run_keep "$exe" keep-crash-save "$c/save/dev-state"
	if [ $code -ne 0 ] || ! grep -q '^\[host\] dev: model not saved: crashed (keep.save crashed on purpose)$' "$dir/keep-crash-save.err" \
		|| [ ! -s "$c/save/dev-state" ] || grep -q '^model ' "$c/save/dev-state" || [ -e "$c/save/dev-state.model" ]; then
		keep_fail "keep-crash-save (exit $code)" keep-crash-save
	fi
	local boom want
	for boom in load overflow; do
		[ $boom = load ] && want='crashed (keep.load crashed on purpose)' || want='crashed (stack overflow)'
		run_keep "$exe" keep-crash-arm-$boom "$c/$boom/dev-state"
		[ $code -eq 0 ] && grep -q "\"boom\":\"$boom\"" "$c/$boom/dev-state.model" 2> /dev/null || keep_fail "keep-crash-arm-$boom (exit $code)" keep-crash-arm-$boom
		run_keep "$exe" keep-crash-load "$c/$boom/dev-state"
		cp "$dir/keep-crash-load.out" "$dir/keep-crash-load-$boom.out"
		cp "$dir/keep-crash-load.err" "$dir/keep-crash-load-$boom.err"
		if [ $code -ne 0 ] || ! grep -qF "[host] dev: model not kept: $want" "$dir/keep-crash-load.err" || ! grep -q 'dev: notice removed' "$dir/keep-crash-load.err"; then
			keep_fail "keep-crash-load, $boom (exit $code)" keep-crash-load
		fi
	done
	[ $fails -eq 0 ] && echo "blitz: dev keep: todos kept ($n bytes) and fresh after a field rename ($why), its production build has no dev mode, init!'s task on the kept model, TodoMVC with keep, a crashing save and load (crash, stack overflow): pass"
	local lp
	for lp in sigterm quit-file; do
		if [ $lp = sigterm ]; then
			bash tests/blitz/dev/run.sh --selftest-keep > "$dir/selftest-$lp.log" 2>&1
		else
			bash tests/blitz/dev/run.sh --selftest-keep --quit-file > "$dir/selftest-$lp.log" 2>&1
		fi || { echo "blitz: FAIL dev keep: the boink dev loop ($lp; tests/blitz/dev/run.sh --selftest-keep)"; tail -40 "$dir/selftest-$lp.log"; fails=$((fails + 1)); continue; }
		tail -1 "$dir/selftest-$lp.log"
	done
	# D4e: the template TodoMVC, which has no keep, through `boink dev --host=blitz` (boink
	# stages keep): kept over a build of a handler's code, a markup handler swapped.
	if bash tests/blitz/dev/run.sh --selftest-keep-tpl > "$dir/selftest-tpl.log" 2>&1; then
		tail -1 "$dir/selftest-tpl.log"
	else
		echo "blitz: FAIL dev keep: the template TodoMVC through boink dev (tests/blitz/dev/run.sh --selftest-keep-tpl)"; tail -40 "$dir/selftest-tpl.log"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ]
}

# Dev mode level 3 in a real window (CI step blitz-dev-window, after the loop of
# run.sh --selftest --window). Nothing is injected, so the model changes by the app's
# arguments: todos (its dev build) starts with 3 todos from them; SIGTERM after the first
# frame saves the model and the window's place through the window loop's turn. The next run,
# with no arguments, opens as "Todos (3)" (the kept model; fresh it would be "Todos (0)") at
# the saved size. A copy whose Model renames `draft` to `entry` opens as "Todos (0)", says
# `model not kept` and shows the notice for its 4 s, then removes it (the window loop's
# wakeup), and closes itself.
keep_window() {
	local dir=$OUT/dev-keep-window exe exe2 st code pid t fails=0
	rm -rf "$dir"
	mkdir -p "$dir/app"
	local BOINK_DEV=1
	export BOINK_DEV
	exe=$(build_app examples/blitz/todos_l3/todos.roc) || { echo "blitz: FAIL dev keep window: todos did not build"; return 1; }
	sed -e 's#"\.\./\.\./\.\./#"../../../../#g' -e 's/draft/entry/g' examples/blitz/todos_l3/todos.roc > "$dir/app/todos_entry.roc"
	cp examples/blitz/todos_l3/tw.css "$dir/app/"
	exe2=$(build_app "$dir/app/todos_entry.roc") || { echo "blitz: FAIL dev keep window: the renamed todos did not build"; return 1; }
	st=$dir/dev-state
	printf '%s\n' 'window main - - 420 500' > "$st"
	BOINK_DEV_STATE="$st" timeout 60 "$exe" milk eggs bread --boink-check > "$dir/1.log" 2>&1 &
	pid=$!
	t=0
	while ! grep -q 'first frame' "$dir/1.log" 2> /dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	sleep 0.5
	kill -TERM "$(pgrep -P "$pid" | head -1)" 2> /dev/null || true
	code=0
	wait "$pid" || code=$?
	if [ $code -ne 0 ] || ! grep -q '"title":"bread"' "$st.model" 2> /dev/null || ! grep -qE '^model [0-9]+$' "$st" || ! grep -qE '^window main [-0-9.]+ [-0-9.]+ 420 500$' "$st"; then
		echo "blitz: FAIL dev keep window: the save on SIGTERM (exit $code)"; grep '\[host\] dev:\|FAIL\|live' "$dir/1.log"; cat "$st" 2> /dev/null; fails=$((fails + 1))
	fi
	code=0
	BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-exit-after 1500 > "$dir/2.log" 2>&1 || code=$?
	if [ $code -ne 0 ] || ! grep -q '\[host\] dev: model kept' "$dir/2.log" || ! grep -q 'window 0: opened "Todos (3)"' "$dir/2.log" || ! grep -q 'dev: window main restored at 420x500' "$dir/2.log"; then
		echo "blitz: FAIL dev keep window: the kept model (exit $code)"; grep '\[host\] dev:\|window 0\|FAIL\|live' "$dir/2.log"; fails=$((fails + 1))
	fi
	code=0
	BOINK_DEV_STATE="$st" timeout 60 "$exe2" --boink-check --boink-exit-after 6000 > "$dir/3.log" 2>&1 || code=$?
	if [ $code -ne 0 ] || ! grep -q '\[host\] dev: model not kept: .*entry' "$dir/3.log" || ! grep -q 'window 0: opened "Todos (0)"' "$dir/3.log" \
		|| ! grep -q 'dev: notice shown' "$dir/3.log" || ! grep -q 'dev: notice removed' "$dir/3.log"; then
		echo "blitz: FAIL dev keep window: the field rename (exit $code)"; grep '\[host\] dev:\|window 0\|FAIL\|live' "$dir/3.log"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] && echo "blitz: dev keep window: saved on SIGTERM in the window loop, kept in the next window (\"Todos (3)\", 420x500), not kept after a field rename (notice shown, removed after 4 s)"
	[ $fails -eq 0 ]
}

run_app() { # src args...
	local exe
	exe=$(build_app "$1") || return 1
	shift
	"$exe" "$@"
}

# Milestone M6: three OS windows from one view (examples/blitz/windows_l3/windows.roc with its
# `prefs` and `bare` arguments): each opens with its title and size, the app idles, and
# closes itself (nothing injected).
windows_check() {
	local exe log=$OUT/windows.log code=0 wl= t
	exe=$(build_app examples/blitz/windows_l3/windows.roc) || return 1
	# WL1: on Wayland, the titles as the compositor got them too: the requests in the Wayland
	# library's WAYLAND_DEBUG log (kept out of the output below).
	if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -z "${DISPLAY:-}" ]; then wl=1; fi
	${wl:+env WAYLAND_DEBUG=1} timeout 60 "$exe" prefs bare --boink-check --boink-exit-after 1500 > "$log" 2>&1 || code=$?
	grep -vE '^\[ *[0-9]+\.[0-9]+\]' "$log" || true
	[ $code -eq 0 ] || { echo "blitz: FAIL windows (exit $code)"; return 1; }
	local want
	for want in 'window 0: "Windows (prefs open)" 420x320' 'window 1: "Preferences" 300x200' 'window 2: "Bare" 240x120'; do
		grep -qF "$want" "$log" || { echo "blitz: FAIL windows: no line with $want"; return 1; }
	done
	if [ -n "$wl" ]; then
		for t in 'Windows (prefs open)' Preferences Bare; do
			grep -qF ".set_title(\"$t\")" "$log" || { echo "blitz: FAIL windows: the compositor got no title \"$t\" (no xdg_toplevel.set_title request with it)"; return 1; }
		done
		echo "blitz: windows: the compositor got the three titles (xdg_toplevel.set_title)"
	fi
	# One GPU device and one vello renderer for the three windows (anyrender patch 0001,
	# counted by 0002); with BOINK_SHARED_GPU=0 one of each per window.
	grep -qF 'gpu: 1 devices, 1 vello renderers for 3 windows (shared)' "$log" || { echo "blitz: FAIL windows: the three windows do not share one device: $(grep -o 'gpu: .*' "$log" || echo 'no gpu line')"; return 1; }
	local log0=$OUT/windows-unshared.log
	code=0
	BOINK_SHARED_GPU=0 timeout 60 "$exe" prefs bare --boink-check --boink-exit-after 1500 > "$log0" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log0"; echo "blitz: FAIL windows with BOINK_SHARED_GPU=0 (exit $code)"; return 1; }
	grep -qF 'gpu: 3 devices, 3 vello renderers for 3 windows (BOINK_SHARED_GPU=0)' "$log0" || { echo "blitz: FAIL windows: BOINK_SHARED_GPU=0 did not make one device per window: $(grep -o 'gpu: .*' "$log0" || echo 'no gpu line')"; return 1; }
	deeplink_check "$exe" || return 1
	echo "blitz: windows ok (three OS windows with their titles and sizes; $(grep -o 'gpu: [0-9]* devices' "$log") for three windows, $(grep -o '[0-9]* devices' "$log0") with BOINK_SHARED_GPU=0)"
}

# RT13: one instance. The app runs with an instance directory of its own (BOINK_INSTANCE_DIR, under
# .tmp: never /tmp, and not XDG_RUNTIME_DIR, which the Wayland socket lives in); a second process
# started with `--route=myapp://posts/3` hands the URL to the first and exits 0 with no window of
# its own; the first maps it to /posts/3 and pushes it. A second URL with a user in its authority is
# dropped by the first, with a log line.
deeplink_check() { # EXE
	local exe=$1 run=$OUT/deeplink-run log=$OUT/deeplink.log log2=$OUT/deeplink-second.log log3=$OUT/deeplink-bad.log code=0 pid i want sock
	sock=
	rm -rf "$run"
	mkdir -p "$run"
	chmod 700 "$run"
	BOINK_INSTANCE_DIR=$run timeout 60 "$exe" --boink-check --boink-exit-after 9000 > "$log" 2>&1 &
	pid=$!
	for i in $(seq 1 100); do
		sock=$(ls "$run"/boink-"$(basename "$exe")"-*.sock 2> /dev/null | head -1 || true)
		[ -n "$sock" ] && [ -S "$sock" ] && break
		sleep 0.1
	done
	[ -n "$sock" ] && [ -S "$sock" ] || { kill "$pid" 2> /dev/null || true; cat "$log"; echo "blitz: FAIL deeplink: the first instance made no socket in $run"; return 1; }
	BOINK_INSTANCE_DIR=$run timeout 20 "$exe" --route=myapp://posts/3 > "$log2" 2>&1 || code=$?
	[ $code -eq 0 ] || { kill "$pid" 2> /dev/null || true; cat "$log2"; echo "blitz: FAIL deeplink: the second launch exited $code (want 0: the first took the URL)"; return 1; }
	! grep -q 'opened' "$log2" || { kill "$pid" 2> /dev/null || true; cat "$log2"; echo "blitz: FAIL deeplink: the second launch opened a window"; return 1; }
	BOINK_INSTANCE_DIR=$run timeout 20 "$exe" --route=myapp://user@evil/x > "$log3" 2>&1 || code=$?
	for i in $(seq 1 100); do
		grep -q 'deep link dropped' "$log" && grep -q 'deep link: myapp://posts/3 -> /posts/3' "$log" && break
		sleep 0.1
	done
	for want in 'deep link: myapp://posts/3 -> /posts/3' 'deep link dropped (a user, a port or an address in the authority): myapp://user@evil/x'; do
		grep -qF "$want" "$log" || { kill "$pid" 2> /dev/null || true; cat "$log"; echo "blitz: FAIL deeplink: the first instance has no line with: $want"; return 1; }
	done
	wait "$pid" || { cat "$log"; echo "blitz: FAIL deeplink: the first instance did not end well"; return 1; }
	[ ! -e "$sock" ] || { echo "blitz: FAIL deeplink: the socket is left after the first instance ended"; return 1; }
	echo "blitz: deeplink ok (a second launch with myapp://posts/3 ended 0 with no window; the first got /posts/3; a URL with a user was dropped; the socket went with the first)"
}

# Milestone M6: the AT-SPI check (tests/blitz/a11y/run.sh) on eight apps. On macOS (M7)
# the Accessibility check of tests/blitz/macos/ax-check.sh on counter and windows.
a11y() {
	local dir=$OUT/a11y-bin a
	mkdir -p "$dir"
	if [ "$OS" = Darwin ]; then
		for a in counter windows; do
			scripts/roc-ok.sh "$ROC" build $ROC_LOWER --output="$dir/$a" "examples/blitz/${a}_l3/$a.roc" > "$OUT/a11y-build-$a.log" 2>&1 || { cat "$OUT/a11y-build-$a.log"; echo "blitz: FAIL a11y: $a did not build"; return 1; }
		done
		sh tests/blitz/macos/ax-check.sh "$dir"
		return
	fi
	for a in examples/blitz/counter_l3/counter.roc:counter examples/blitz/todos_l3/todos.roc:todos examples/widgets_l3/blitz.roc:widgets tests/blitz/a11y/titles.roc:titles tests/blitz/a11y/files.roc:files tests/blitz/a11y/keys.roc:keys tests/blitz/a11y/dialog.roc:dialog examples/blitz/windows_l3/windows.roc:windows; do
		rm -f "$dir/${a#*:}"
		scripts/roc-ok.sh "$ROC" build $ROC_LOWER --output="$dir/${a#*:}" "${a%:*}" > "$OUT/a11y-build-${a#*:}.log" 2>&1 || { cat "$OUT/a11y-build-${a#*:}.log"; echo "blitz: FAIL a11y: ${a%:*} did not build"; return 1; }
	done
	sh tests/blitz/a11y/run.sh "$dir"
}

# The window smoke check: open, first frame, 3 s idle, close (self-closing, no input).
# Frames the host may ask for in the idle 3 s (Q16: it asks for none).
IDLE_HOST=0
window_check() {
	local src=${1:-examples/blitz/todos_l3/todos.roc} exe log=$OUT/window.log code=0
	exe=$(build_app "$src") || return 1
	mkdir -p "$ROOT/.tmp/screens/blitz-m2"
	timeout 60 "$exe" --boink-check --boink-exit-after 3000 --boink-screenshot "$ROOT/.tmp/screens/blitz-m2/$(basename "$src" .roc)-window.png" > "$log" 2>&1 || code=$?
	cat "$log"
	[ $code -eq 0 ] || { echo "blitz: FAIL window $src (exit $code)"; return 1; }
	# Idle: at most 150 ms of CPU and IDLE_HOST frames by the host in the 3 s after the
	# first frame. Q16: a frame after an event (the user's pointer over the window on a
	# shared desktop, a focus change) or that only the system asked for (winit's
	# decorations) is not the host's; the host counts its own ("N by the host").
	local cpu frames host
	cpu=$(sed -n 's/.*idle 3000 ms after the first frame: \([0-9]*\) ms CPU, .*/\1/p' "$log")
	frames=$(sed -n 's/.*idle 3000 ms after the first frame: [0-9]* ms CPU, \([0-9]*\) frames.*/\1/p' "$log")
	host=$(sed -n 's/.*idle 3000 ms after the first frame: .* total), \([0-9]*\) by the host,.*/\1/p' "$log")
	if [ -z "$cpu" ] || [ -z "$host" ] || [ "$cpu" -gt 150 ] || [ "$host" -gt "$IDLE_HOST" ]; then
		echo "blitz: FAIL window $src: not idle (CPU ${cpu:-?} ms, ${frames:-?} frames in 3 s, ${host:-?} by the host; want at most $IDLE_HOST)"
		return 1
	fi
	echo "blitz: window $src ok (idle: $cpu ms CPU, $frames frames in 3 s, $host by the host)"
}

# Desktop work queue Q8 (docs/ANIMATION_DESIGN.md, A0): in a real window, frames run while
# a CSS animation runs and stop when it ends. tests/parity/anim/anim_blitz.roc starts a 1 s
# `@keyframes` animation (#a1) at its first frame; in the 3 s after it, the last frame
# must come within 2 s (the animation's second plus slack), and frames must have run
# (at least 10: the animation was drawn). Before the clock fix the animation never ended
# and the window drew frames until it closed. Nothing is injected.
# Frames allowed after the animations' end in the animation window check (Q13).
ANIM_AFTER=3
anim_window_check() {
	# Q13: the check follows the host's report of the animations' end (the first frame
	# at which no document animates), not wall time from the start, so a loaded machine
	# that draws late still passes, and a window that never idles still fails: the
	# animations must end within the run, and at most ANIM_AFTER frames by the host may
	# follow their end (the animationend handler's model write redraws once; Q16: a frame
	# after an event, such as the user's pointer, is not the host's).
	local exe log=$OUT/anim-window.log code=0 frames last ended after line
	exe=$(build_app tests/parity/anim/anim_blitz.roc) || return 1
	timeout 60 "$exe" --boink-check --boink-exit-after 3000 > "$log" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log"; echo "blitz: FAIL anim window (exit $code)"; return 1; }
	line=$(grep 'idle 3000 ms after the first frame: ' "$log")
	frames=$(echo "$line" | sed -n 's/.*idle 3000 ms after the first frame: [0-9]* ms CPU, \([0-9]*\) frames.*/\1/p')
	last=$(echo "$line" | sed -n 's/.*, the last \([0-9]*\) ms after the first.*/\1/p')
	ended=$(echo "$line" | sed -n 's/.*, the animations ended \([0-9]*\) ms after the first.*/\1/p')
	after=$(echo "$line" | sed -n 's/.*frames after their end (\([0-9]*\) by the host).*/\1/p')
	if [ -z "$frames" ] || [ "$frames" -lt 10 ] || [ -z "$ended" ] || [ -z "$after" ] || [ "$after" -gt "$ANIM_AFTER" ]; then
		cat "$log"
		echo "blitz: FAIL anim window: ${frames:-?} frames, the animations $( [ -n "$ended" ] && echo "ended $ended ms after the first frame, ${after:-?} frames after their end" || echo "never ended" ) (want at least 10 frames, an end, at most $ANIM_AFTER frames by the host after it)"
		return 1
	fi
	echo "blitz: anim window ok ($frames frames while the 1 s animation ran; it ended $ended ms after the first frame, $after frame(s) after its end, the last frame at $last ms; idle after)"
}

# Step A9 (docs/ANIMATION_DESIGN.md 8.7.5): in a real window, a mounted `frame`
# subscription draws frames, and the loop goes idle after its UNSUB.
# tests/blitz/queue/frame.roc steps a 1 s tween from its first frame; the subscription goes
# when the value settled. In the 3 s after the first frame, frames must have run (at least
# 10), the frame subscription must have ended (the host reports it as the animations' end),
# and at most ANIM_AFTER frames by the host may follow its end. Nothing is injected.
frame_window_check() {
	local exe log=$OUT/frame-window.log code=0 frames ended after line
	exe=$(build_app tests/blitz/queue/frame.roc) || return 1
	timeout 60 "$exe" --boink-check --boink-exit-after 3000 > "$log" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log"; echo "blitz: FAIL frame window (exit $code)"; return 1; }
	line=$(grep 'idle 3000 ms after the first frame: ' "$log")
	frames=$(echo "$line" | sed -n 's/.*idle 3000 ms after the first frame: [0-9]* ms CPU, \([0-9]*\) frames.*/\1/p')
	ended=$(echo "$line" | sed -n 's/.*, the animations ended \([0-9]*\) ms after the first.*/\1/p')
	after=$(echo "$line" | sed -n 's/.*frames after their end (\([0-9]*\) by the host).*/\1/p')
	if [ -z "$frames" ] || [ "$frames" -lt 10 ] || [ -z "$ended" ] || [ -z "$after" ] || [ "$after" -gt "$ANIM_AFTER" ]; then
		cat "$log"
		echo "blitz: FAIL frame window: ${frames:-?} frames, the frame subscription $( [ -n "$ended" ] && echo "ended $ended ms after the first frame, ${after:-?} frames by the host after its end" || echo "never ended" ) (want at least 10 frames, an end, at most $ANIM_AFTER frames by the host after it)"
		return 1
	fi
	echo "blitz: frame window ok ($frames frames while the 1 s tween ran; its frame subscription ended $ended ms after the first frame, $after frame(s) by the host after its end; idle after)"
}

# Step A4 leftover, done in A5 (docs/ANIMATION_DESIGN.md 8.4): in a real window the loop
# wakes at the 10 s guard of a leave with no other input. tests/blitz/queue/guard.roc
# hides a part 300 ms after the start; its outro is a paused animation (no frames, no end),
# so only the guard ends the leave, near 10 s after the first frame. Without the wake the
# leave would end only at the exit (14 s). The window draws no frames while the leave
# waits: at most GUARD_FRAMES frames by the host in the 14 s (the hide and the REMOVE
# redraw once each). Nothing is injected.
GUARD_FRAMES=2
guard_window_check() {
	local exe log=$OUT/guard-window.log code=0 at line host
	exe=$(build_app tests/blitz/queue/guard.roc) || return 1
	timeout 60 "$exe" --boink-check --boink-exit-after 14000 > "$log" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log"; echo "blitz: FAIL guard window (exit $code)"; return 1; }
	at=$(sed -n 's/.*window: 1 outro(s) ended \([0-9]*\) ms after the first frame.*/\1/p' "$log" | head -1)
	line=$(grep 'idle 14000 ms after the first frame: ' "$log")
	host=$(echo "$line" | sed -n 's/.* total), \([0-9]*\) by the host,.*/\1/p')
	if [ -z "$at" ] || [ "$at" -lt 9000 ] || [ "$at" -gt 12000 ] || [ -z "$host" ] || [ "$host" -gt "$GUARD_FRAMES" ]; then
		cat "$log"
		echo "blitz: FAIL guard window: the outro ended ${at:-never} ms after the first frame (want 9000 to 12000), ${host:-?} frames by the host (want at most $GUARD_FRAMES)"
		return 1
	fi
	echo "blitz: guard window ok (the loop woke at the guard: the outro ended $at ms after the first frame; $host frame(s) by the host in 14 s)"
}

# BL1: the counter and the template TodoMVC in a real window on Wayland, in weston
# (scripts/hidden-display.sh --wayland, tests/blitz/wayland/run.sh): each opens, draws, takes
# an action over AT-SPI and closes; with the compositor's socket gone the counter opens nothing.
wayland_check() {
	local counter todomvc code=0
	counter=$(build_app examples/blitz/counter_l3/counter.roc) || return 1
	todomvc=$(build_app examples/blitz/todomvc/app.roc) || return 1
	sh tests/blitz/wayland/run.sh "$counter" "$todomvc" || code=$?
	[ $code -ne 77 ] || echo "blitz: wayland skipped"
	return $code
}

# WL1: the windowing system of every window a window check opened, from the host's `opened`
# lines ("[host] window K: opened ... on wayland") in the logs it left under $OUT and TMPDIR (the
# build directories aside; a log a later case wrote over counts once). With
# BLITZ_WINDOW_SYSTEM (x11 or wayland; scripts/ci.sh sets it for its window steps), a window
# on another system fails, and so does a check that left no `opened` line.
windowed() { # COMMAND...: COMMAND, then the tally of its windows
	local stamp=$OUT/windowed.stamp code=0 tally other
	: > "$stamp"
	"$@" || code=$?
	tally=$(find "$OUT" "$TMPDIR" \( -path "$CARGO_TARGET_DIR" -o -path "$OUT/target" -o -path "$OUT/zig-cache" -o -path "$OUT/zig-global-cache" \) -prune -o \
		-type f ! -perm -u+x -newer "$stamp" -size -64M -print0 2> /dev/null |
		xargs -0 -r grep -ahoE '^\[host\] window [0-9]+: opened .* on [a-z0-9]+$' 2> /dev/null | sed 's/.* on //' | sort | uniq -c | awk '{printf "%s%s on %s", sep, $1, $2; sep = ", "}' || true)
	echo "blitz: windows opened: ${tally:-none found in the logs}"
	[ -n "${BLITZ_WINDOW_SYSTEM:-}" ] || return $code
	other=$(echo "$tally" | tr ',' '\n' | sed 's/^ *//' | grep -v " on $BLITZ_WINDOW_SYSTEM\$" | paste -sd ',' - | sed 's/,/, /g' || true)
	if [ -z "$tally" ]; then
		echo "blitz: FAIL: no window's \`opened\` line in the logs (want windows on $BLITZ_WINDOW_SYSTEM)"
		code=1
	elif [ -n "$other" ]; then
		echo "blitz: FAIL: windows not on $BLITZ_WINDOW_SYSTEM: $other"
		code=1
	fi
	return $code
}

# Desktop work queue Q6a: the system colour scheme from a fake XDG desktop portal in a
# private D-Bus session (tests/blitz/theme/run.sh): the todos window is dark, light or
# follows a change as the portal says; Q6b M2: examples/blitz/scheme_l3/scheme.roc, the values Roc
# gets from Html.on_scheme and Html.on_reduced_motion. A skip (77: no AT-SPI launcher for the private
# session, no python3-gi) is reported, not failed.
theme_check() {
	local exe scheme code=0
	exe=$(build_app examples/blitz/todos_l3/todos.roc) || return 1
	scheme=$(build_app examples/blitz/scheme_l3/scheme.roc) || return 1
	sh tests/blitz/theme/run.sh "$exe" "$scheme" || code=$?
	case $code in
	0) echo "blitz: theme ok (the portal's color-scheme: dark, light, no preference, version 1, SettingChanged, no portal; reduced-motion: 4 cases; Roc's media subscriptions: 3 cases)" ;;
	77) echo "blitz: theme skipped (no private session or python3-gi)" ;;
	*) echo "blitz: FAIL theme (exit $code)"; return 1 ;;
	esac
}

# DF5, OP2, LK1: links of tests/blitz/links/links.roc clicked over AT-SPI in a real window and
# followed with Enter, with a fake `xdg-open` that writes its arguments down
# (tests/blitz/links/run.sh); then OP3: the window of tests/blitz/opener/opener.roc closed while
# fake openers run (tests/blitz/opener/run.sh). A skip (77: no AT-SPI launcher, no python3-gi
# Atspi) is reported, not failed, and so is one of the Enter part alone.
link_check() {
	local exe code=0
	exe=$(build_app tests/blitz/links/links.roc) || return 1
	sh tests/blitz/links/run.sh "$exe" || code=$?
	case $code in
	0) echo "blitz: links ok (http, https and mailto reach the opener; other schemes and links inside the app do not)" ;;
	77) echo "blitz: links skipped (no AT-SPI)" ;;
	*) echo "blitz: FAIL links (exit $code)"; return 1 ;;
	esac
	code=0
	exe=$(build_app tests/blitz/opener/opener.roc) || return 1
	sh tests/blitz/opener/run.sh "$exe" || code=$?
	case $code in
	0) echo "blitz: opener ok (what Desktop.open! started outlives its window)" ;;
	77) echo "blitz: opener skipped (no AT-SPI)" ;;
	*) echo "blitz: FAIL opener (exit $code)"; return 1 ;;
	esac
}

# GP1: an app with no usable GPU ends with status 1 and one line (tests/blitz/gpu/run.sh):
# later.roc with no Vulkan driver, and with a Vulkan layer that makes one call fail, for the
# first window and a later one. Linux only (Vulkan). A skip (77: no lavapipe) is reported, not
# failed.
gpu_check() {
	local exe so=$OUT/gpu-fail-layer.so code=0
	[ "$OS" = Linux ] || { echo "blitz: gpu skipped (the check is for Vulkan on Linux)"; return 0; }
	exe=$(build_app tests/blitz/gpu/later.roc) || return 1
	env ZIG_LOCAL_CACHE_DIR="$OUT/zig-cache" ZIG_GLOBAL_CACHE_DIR="$OUT/zig-global-cache" tools/zig/zig cc -shared -fPIC -O1 -o "$so" tests/blitz/gpu/fail_layer.c || { echo "blitz: FAIL gpu: the layer did not build"; return 1; }
	bash tests/blitz/gpu/run.sh "$exe" "$so" || code=$?
	case $code in
	0) echo "blitz: gpu ok (no usable GPU: one line and exit 1, for the first window and a later one)" ;;
	77) echo "blitz: gpu skipped (no lavapipe)" ;;
	*) echo "blitz: FAIL gpu (exit $code)"; return 1 ;;
	esac
}

# `<canvas data-gpu>` (tests/blitz/gpu_surface/run.py): its own Xvfb, so no hidden-display.sh.
gpu_surface_check() {
	local exe
	exe=$(build_app tests/blitz/gpu_surface/surface.roc) || { echo "blitz: FAIL gpu-surface: the app did not build"; return 1; }
	python3 -I tests/blitz/gpu_surface/run.py "$exe"
}

# The window step (blitz-window): APP, or todos and then the checks of the other windows.
window_all() {
	window_check "$@" || return 1
	[ $# -gt 0 ] || { theme_check && link_check && gpu_check && anim_window_check && frame_window_check && guard_window_check; }
}

# The dev window step (blitz-dev-window): the dev loop, level 3 and level 2 in real windows.
dev_window() {
	bash tests/blitz/dev/run.sh --selftest --window && keep_window && specs_window
}

bless() {
	host
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		timeout 60 "$exe" --boink-check --boink-script "$2" > "$3" || echo "blitz: $1 exited $? (check $3)"
		echo "blitz: wrote $3"
	done
	BLESS=1 ui
}

# `scripts/blitz.sh jobs-tests [TARGET]`: the unit test binaries of the scheduler (boink-sched)
# and of the host in $OUT/jobs-tests/TARGET/ with tests/blitz/jobs/run.sh. For this machine
# (the default) it runs them; for another target it cross-builds them only (with_cross).
jobs_tests() {
	local t=${1:-$NATIVE} dir crate name file exe
	dir=$OUT/jobs-tests/$t
	if [ "$t" != "$NATIVE" ] && ! target_installed "$t"; then echo "blitz: jobs-tests $t: skipped (rustup target add $t)"; return 77; fi
	sources || return 1
	rm -rf "$dir"
	mkdir -p "$dir"
	for crate in sched host; do
		case $crate in
		sched) name=boink_sched file=boink-sched-tests ;;
		host) name=host file=blitz-host-tests ;;
		esac
		if [ "$t" = "$NATIVE" ]; then
			(cd "$PF/$crate" && "$CARGO" test --release -j6 --no-run --message-format=json-render-diagnostics) > "$dir/$crate.json" || return 1
		else
			(cd "$PF/$crate" && with_cross "$t" "$CARGO" test --release -j6 --no-run --target "$t" --message-format=json-render-diagnostics) > "$dir/$crate.json" || return 1
		fi
		exe=$(python3 -I -c 'import json,sys
for l in open(sys.argv[1]):
    try: m = json.loads(l)
    except ValueError: continue
    if m.get("reason") == "compiler-artifact" and m.get("executable") and m["profile"]["test"] and m["target"]["name"] == sys.argv[2]: print(m["executable"])' "$dir/$crate.json" "$name" | tail -1)
		[ -n "$exe" ] || { echo "blitz: FAIL jobs-tests: no test binary of $name"; return 1; }
		case $exe in *.exe) file=$file.exe ;; esac
		cp "$exe" "$dir/$file"
		rm "$dir/$crate.json"
	done
	cp tests/blitz/jobs/run.sh "$dir/"
	echo "blitz: jobs-tests: $(ls "$dir" | tr '\n' ' ')in $dir"
	[ "$t" != "$NATIVE" ] || bash "$dir/run.sh" "$dir"
}

case ${1:-} in
glue) shift; glue "$@" ;;
jobs-mutants) sources && python3 -I tests/blitz/jobs/mutants.py "$CARGO" ;;
sources) sources ;;
host) host ;;
host-deps) with_host_lock host_deps ;;
cross-deps) cross_deps "${2:?cross-deps TRIPLE}" ;;
cross-host) sources && cross_host "${2:?cross-host TRIPLE}" ;;
test) test_all ;;
unit) unit_tests; [ "$UNIT_FAILS" -eq 0 ] ;;
crt) shift; crt "$@" ;;
crt-files)
	[ "$OS" = Linux ] || { echo "blitz: crt-files: the C runtime files are made on Linux only" >&2; exit 1; }
	if [ -n "${2:-}" ]; then with_host_lock crt_files_of "$2"; else with_host_lock crt_files "$TARGET" "$(uname -m)"; fi
	;;
bless) bless ;;
fiberpf) fiberpf ;;
scripted) scripted ;;
real) shift; host > /dev/null; real ;;
net) net ;;
ui) shift; host > /dev/null; ui "$@" ;;
perf) host > /dev/null; tests/blitz/perf/run.sh; ROC="$ROC" tests/blitz/perf/biglist.sh ;;
run) shift; host > /dev/null; run_app "$@" ;;
build) shift; host > /dev/null; build_app "$@" ;;
spec-host) with_host_lock spec_host "${2:-release}" ;;
boink-bin) with_host_lock boink_bin ;;
dev-specs) shift; host > /dev/null; if [ "${1:-}" = --window ]; then specs_window; else specs_test; fi ;;
sets) host > /dev/null; sets ;;
scopes) host > /dev/null; scopes ;;
edits) host > /dev/null; edits ;;
allocs) host > /dev/null; allocs ;;
dev) shift; host > /dev/null; if [ "${1:-}" = --window ]; then windowed dev_window; else dev_test; fi ;;
window) shift; host > /dev/null; windowed window_all "$@" ;;
gpu) host > /dev/null; gpu_check ;;
gpu-surface) host > /dev/null; gpu_surface_check ;;
windows) host > /dev/null; windowed windows_check ;;
wayland) host > /dev/null; windowed wayland_check ;;
a11y) host > /dev/null; a11y ;;
cross) shift; cross "$@" ;;
jobs-tests) shift; jobs_tests "$@" ;;
windows-bundle) windows_bundle ;;
*) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
