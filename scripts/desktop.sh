#!/usr/bin/env bash
# The desktop platform (platforms/desktop, docs/gpu/blitz-design.md): glue, host, tests.
#
#   scripts/desktop.sh glue [--check]   regenerate both glues from platforms/desktop/main.roc
#                                       with the pinned glue scripts (platforms/desktop/glue/,
#                                       from the Roc source at the compiler's commit); --check
#                                       fails when the committed glue is stale
#   scripts/desktop.sh blitz            the patched Blitz sources: a checkout of the rev pinned in
#                                       platforms/desktop/host/Cargo.toml with the patch series of
#                                       platforms/desktop/patches/blitz applied, in
#                                       .tmp/desktop/blitz-src (the host's [patch] source); made
#                                       again when the rev or a patch changes. From cargo's git
#                                       database when it has the rev, else from GitHub; also
#                                       anyrender_vello 0.16.0 with platforms/desktop/patches/
#                                       anyrender (M7: one GPU device for all windows) in
#                                       .tmp/desktop/anyrender-src, and accesskit_atspi_common
#                                       0.21.1 with platforms/desktop/patches/accesskit (Q3:
#                                       expanded, sort, active descendant) in
#                                       .tmp/desktop/accesskit-src, and stylo 0.24.0 with
#                                       platforms/desktop/patches/stylo (Q4: accent-color;
#                                       Q8: prefers-reduced-motion, @starting-style; Q8a:
#                                       no transition from animations; Q8b: pseudo-elements'
#                                       @starting-style; Q8d: pseudo-elements' animations
#                                       in their transitions; Q8e: forwards fills kept;
#                                       E2: underlying values without animations) in
#                                       .tmp/desktop/stylo-src, and stylo_atoms 0.24.0 with
#                                       platforms/desktop/patches/stylo_atoms (Q8: the
#                                       prefers-reduced-motion atom) in .tmp/desktop/stylo-src
#   scripts/desktop.sh host             blitz, then cargo build of the host (build.rs builds the Zig engine),
#                                       then platforms/desktop/targets/<this machine's target>/
#                                       (x64glibc, arm64glibc, arm64mac or x64mac): libhost.a
#                                       and, on Linux, the glibc start files for `roc build`;
#                                       on macOS the SDK's .tbd stubs of libobjc and the
#                                       frameworks (xcrun; M7)
#   scripts/desktop.sh test             host, the engine's Zig unit tests, the Rust unit tests of
#                                       the host and the scheduler (boink-sched), `roc build` of the
#                                       M0 apps and their headless scripts against the expected
#                                       output, the compiler-rt check, the M1 suites: sched,
#                                       fiberpf and scripted, then the Blitz scripts (ui), the
#                                       sets, the allocation gate's mutant and dev mode (sets,
#                                       allocs, dev), then the real IO suites
#                                       (net, real). CI runs it in two parts (scripts/ci.sh
#                                       desktop-test-1: unit sched fiberpf scripted net real;
#                                       desktop-test-2: ui sets allocs dev)
#   scripts/desktop.sh unit             the head of test: host, the engine's Zig unit tests, the
#                                       Rust unit tests of the host and the scheduler, the glue
#                                       check, the M0 apps' headless scripts and the
#                                       compiler-rt check
#   scripts/desktop.sh ui [NAME...]     the headless harness scripts (tests/desktop/m2, m3, m4): the
#                                       apps on a real Blitz document with synthetic input, no
#                                       window (`--boink-ui`, the bundled font), against
#                                       NAME.expected and their rect and pixel goldens
#                                       (tests/desktop/m3/goldens); NAME is m3/textsync or
#                                       textsync; a failing pixel golden leaves the actual image
#                                       in .tmp/desktop/ui/actual/
#   scripts/desktop.sh sets             the read and write sets on the desktop: the TodoMVC
#                                       template (examples/desktop/todomvc_tpl) on the `ops`
#                                       flavor and on the plain platform, the same DOM after
#                                       each step of tests/desktop/sets/todomvc.txt, fewer hole
#                                       calls with the sets, and the mutant with wrong read
#                                       sets caught by the debug check, the item label
#                                       mutant of the todos toggle (W6); then scopes
#   scripts/desktop.sh scopes           WRITES W2 on the plain platform: the L3 label scopes and
#                                       write labels of tests/desktop/sets/scopes.roc against
#                                       the same view without labels (fewer hole calls, also
#                                       for replies and task writes), and its mutant
#   scripts/desktop.sh edits            WRITES W5 (edit reports) on the plain platform:
#                                       tests/desktop/sets/edits.roc with edits.txt (the
#                                       reports applied: fewer hole and keys calls and Roc
#                                       allocations), the same DOM as a copy without
#                                       reports, a report that does not fit falls back, and
#                                       the mutant without say! kind 10 fails (in sets)
#   scripts/desktop.sh allocs           the allocation gate (docs/TEMPLATES_DESIGN.md 12.3): the
#                                       `allocs NAME` lines of the harness scripts check the
#                                       last update's Roc allocation calls and bytes against
#                                       tests/desktop/alloc_limits.txt (in ui and sets); this
#                                       step shows that a mutant of todos with one more copy
#                                       per update fails its limits. ALLOC_RECORD=1: run the
#                                       scripts with `allocs` lines and print the measured
#                                       lines (`alloc-limit KEY CALLS BYTES`) instead
#   scripts/desktop.sh ops              write platforms/desktop/ops.roc (the `ops` flavor)
#                                       and print its path
#   scripts/desktop.sh flavors          write every flavor of `boink flavor --list` (5 files)
#                                       and print their paths (scripts/package-desktop.sh)
#   scripts/desktop.sh dev [--window]   dev mode levels 1 and 3 (host/src/dev.rs), headless: the
#                                       state round trip, SIGTERM, the quit file, the error overlay
#                                       (tests/desktop/dev/*.txt) and the loop of `boink dev`
#                                       imitated (tests/desktop/dev/run.sh --selftest); the kept
#                                       model (keep-*.txt: todos, a field rename, an app without
#                                       keep, init!'s tasks, TodoMVC on ops_keep) and the loop
#                                       with it (run.sh --selftest-keep, SIGTERM and quit file;
#                                       --selftest-keep-tpl: template TodoMVC through
#                                       `boink dev --host=desktop`);
#                                       markup with no build (level 2, dev-specs);
#                                       --window: the loop in real windows (needs a display),
#                                       then the kept model in a real window (keep_window) and
#                                       level 2 in a real window (specs_window)
#   scripts/desktop.sh dev-host         the dev host (cargo feature `dev`: dev mode level 2) in
#                                       platforms/desktop/targets/dev/<rt>/ for the `ops_dev` and
#                                       `ops_keep_dev` flavors (BOINK_DEV_HOST=1 build)
#   scripts/desktop.sh spec-host        the spec host (cargo feature `spec`: the spec driver,
#                                       `--boink-spec`, docs/BOINK_SPECS.md 6.2) in
#                                       platforms/desktop/targets/spec/<rt>/ and spec.roc, the
#                                       platform that links it; prints spec.roc's path
#   scripts/desktop.sh dev-specs [--window]   dev mode level 2 alone (part of dev): new markup
#                                       from dev-specs swapped with no build (specs_test)
#   scripts/desktop.sh run APP.roc [ARGS...]   build APP and run it in a window
#   scripts/desktop.sh build APP.roc    build APP and print the binary's path; an app in a
#                                       directory with .boink templates is built by boink, and
#                                       with the `ops` flavor of the platform when it exposes
#                                       `ops` (BOINK_FLAVOR=view: the plain platform); with
#                                       BOINK_DEV_KEEP=1 also `keep` when it exposes `keep` (dev
#                                       mode level 3: `keep`, `ops_keep`; as boink dev chooses)
#   scripts/desktop.sh window [APP.roc] the window smoke check on this display: APP (default
#                                       examples/desktop/todos.roc) opens, paints, stays idle for
#                                       3 s (CPU and frames reported) and closes itself; a
#                                       screenshot of the window's document. Not part of `test`
#                                       (it needs a display: CI step desktop-window); nothing is
#                                       injected. Without APP, then the theme check (Q6a,
#                                       tests/desktop/theme): todos against a fake desktop portal's
#                                       colour scheme in a private D-Bus session, and the
#                                       animation check (Q8): frames stop when a CSS
#                                       animation ends, the frame check (A9): frames run while a
#                                       frame subscription is mounted and stop after its UNSUB,
#                                       and the guard check (A5): the loop wakes at the 10 s
#                                       guard of a leave
#   scripts/desktop.sh windows          the multi-window check on this display (M6): the windows
#                                       test app with three OS windows (main, preferences,
#                                       bare) opens, paints, idles 1.5 s and closes itself;
#                                       every window's title and size reported and checked;
#                                       the three share one GPU device and vello renderer
#                                       (anyrender patches 0001, 0002), and with
#                                       BOINK_SHARED_GPU=0 make three of each
#   scripts/desktop.sh a11y             the AT-SPI check (M6, tests/desktop/a11y): counter,
#                                       todos, widgets and windows in real windows on this
#                                       display, read and acted on over AT-SPI in a private
#                                       D-Bus session with a private HOME and memory GSettings
#                                       (the user's session and settings are never touched;
#                                       M7: fails when the user's dconf database changed);
#                                       skipped (exit 77) without a display, dbus-run-session
#                                       or python3-gi Atspi. On macOS: counter and windows over
#                                       the Accessibility API (tests/desktop/macos/ax-check.sh)
#   scripts/desktop.sh cross [TARGET...]   M7: the host cross-built from Linux (Zig as C
#                                       compiler and linker) for x86_64-pc-windows-gnullvm,
#                                       aarch64-unknown-linux-gnu, aarch64-apple-darwin and
#                                       x86_64-apple-darwin: the scheduler's unit tests linked,
#                                       libhost.a, the counter linked (macOS: up to the SDK's
#                                       frameworks), the compiler-rt check; exit 77 when no
#                                       target is installed (rustup target add)
#   scripts/desktop.sh windows-bundle   M7: cross x86_64-pc-windows-gnullvm, then the Windows
#                                       test bundle .tmp/desktop/boink-desktop-windows-tests.zip
#                                       (tests/desktop/README-os.md)
#   scripts/desktop.sh sched [NAME...]  the task scripts (tests/desktop/sched, ports of the DVUI
#                                       scheduler suite): seeds 0 to 20 and parity with the DVUI
#                                       goldens (tests/desktop/sched/run.sh); all when no NAME
#   scripts/desktop.sh fiberpf          the fiber test platform (tests/desktop/fiberpf): stack
#                                       overflow on a fiber, crash isolation, the canary, at
#                                       --opt speed and dev
#   scripts/desktop.sh scripted         task logic under `Io.scripted` with no host
#                                       (tests/desktop/scripted, the DVUI suite's programs)
#   scripts/desktop.sh real             the real IO suite (milestone M4, tests/desktop/real/run.sh):
#                                       the CLI ports (tests/desktop/real/apps: stdio, lines, tool,
#                                       fsprobe, wsprobe) with --boink-run and the task scripts of
#                                       the sched apps with `real` against the local servers of
#                                       tests/dvui/net/servers.py (HTTP, HTTPS, ws, wss)
#   scripts/desktop.sh net              the wire tests of the HTTP and WebSocket clients (cargo
#                                       test of hostio::net_tests, tests/desktop/net/run.sh)
#                                       against the same local servers
#   scripts/desktop.sh crt APP.roc...   the compiler-rt check (after test or bless built the
#                                       apps): no symbol strong in two of the Roc app and
#                                       builtins, the Zig engine and Rust
#   scripts/desktop.sh perf             the performance pass's benchmarks (docs/gpu/PERF-PASS.md,
#                                       D1 and D2): host, then tests/desktop/perf/run.sh (resolve
#                                       times per update of lists, documents and tables built from
#                                       ops, 1k to 50k nodes) and tests/desktop/perf/biglist.sh
#                                       (`bench wheel` on examples/biglist, culled and not). Times
#                                       only, no pass or fail; not part of `test` (its counter
#                                       tests are: the host's unit tests, perf.rs)
#   scripts/desktop.sh bless            run the M0 and Blitz scripts and write the expected outputs
#                                       and the rect and pixel goldens (BOINK_BLESS=1)
#   scripts/desktop.sh bless-sched NAME...   write tests/desktop/sched/NAME.expected (seed 0)
#
# Environment: ROC (default tools/roc/roc), CARGO (default cargo on PATH, else
# ~/.cargo/bin/cargo), CARGO_TARGET_DIR (default .tmp/desktop/target), TMPDIR (.tmp/tmp).
# Runs under bash 3.2 and BSD tools (macOS) as under Linux (M7); Windows runs bundles
# made here (windows-bundle). Environment for timing: BOINK_LOG_TIMING=1 logs each window's
# creation, renderer and first frame; BOINK_SHARED_GPU=0 gives each window its own device.
# Heavy steps are meant to run inside a memory-capped scope (scripts/ci.sh steps
# desktop-test-1 and desktop-test-2 do that, each part of test under its own 600 s cap):
#   systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 scripts/desktop.sh test
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
mkdir -p "$ROOT/.tmp/tmp" "$ROOT/.tmp/desktop"
export TMPDIR=$ROOT/.tmp/tmp
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/desktop/target}
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
export PATH=$(dirname "$CARGO"):$PATH
PF=platforms/desktop
OUT=$ROOT/.tmp/desktop
# Milestone M7: this machine's OS and the Roc target its host builds for (Linux x64 and
# AArch64, macOS arm64 and x64). Under bash 3.2 (macOS) and GNU or BSD tools; Windows
# runs the binaries cross-built here (tests/desktop/README-os.md, tests/desktop/windows/).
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
	"examples/desktop/counter.roc tests/desktop/m0/counter.txt tests/desktop/m0/counter.expected"
	"tests/desktop/m0/lists.roc tests/desktop/m0/lists.txt tests/desktop/m0/lists.expected"
	"tests/desktop/queue/leave.roc tests/desktop/m0/leave.txt tests/desktop/m0/leave.expected"
)

# The Blitz scripts (the headless harness, `--boink-ui`): DIR/NAME and the app source; the
# script is tests/desktop/DIR/NAME.txt, its output DIR/NAME.expected, its rect and pixel
# goldens in tests/desktop/DIR/goldens/. M2: the first five; M3: the harness suites; M4:
# the clipboard of text fields, remote images refused and images from data. A name under
# parity/ is a script both hosts run (tests/parity/, Q14): tests/parity/DIR/NAME.txt.
UI=(
	"m2/counter examples/desktop/counter.roc"
	"m2/lists tests/desktop/m0/lists.roc"
	"m2/todos examples/desktop/todos.roc"
	"m2/ime examples/desktop/todos.roc"
	"m2/events tests/desktop/m2/events.roc"
	"m3/textsync tests/desktop/m3/forms.roc"
	"m3/signup tests/desktop/m3/forms.roc"
	"m3/radio tests/desktop/m3/forms.roc"
	"m3/textarea tests/desktop/m3/forms.roc"
	"m3/placeholder tests/desktop/m3/forms.roc"
	"m3/textedit tests/desktop/m3/forms.roc"
	"m3/focus tests/desktop/m3/forms.roc"
	"m3/layout tests/desktop/m3/layout.roc"
	"m3/resize tests/desktop/m3/layout.roc"
	"m3/scroll tests/desktop/m3/layout.roc"
	"m3/overlays tests/desktop/m3/layout.roc"
	"m3/hidpi tests/desktop/m3/layout.roc"
	"m3/css tests/desktop/m3/layout.roc"
	"m3/scheme tests/desktop/m3/layout.roc"
	"m3/pixels tests/desktop/m3/layout.roc"
	"m3/shortcuts tests/desktop/m3/keys.roc"
	"m3/tabbing tests/desktop/m3/keys.roc"
	"m3/debounce tests/desktop/m3/keys.roc"
	"m3/counter examples/desktop/counter.roc"
	"m3/todos examples/desktop/todos.roc"
	"m3/todos-look examples/desktop/todos.roc"
	"m3/todos-flip examples/desktop/todos.roc"
	"m4/clipboard tests/desktop/m3/forms.roc"
	"m4/images tests/desktop/m4/images.roc"
	"m5/biglist examples/biglist/desktop.roc"
	"m5/biglist-focus examples/biglist/desktop.roc"
	"m5/biglist-look examples/biglist/desktop.roc"
	"perf/keys examples/desktop/switch_keys.roc"
	"m5/space tests/desktop/m3/forms.roc"
	"m5/ui-select examples/widgets/desktop.roc"
	"m5/ui-menu examples/widgets/desktop.roc"
	"m5/ui-dialog examples/widgets/desktop.roc"
	"m5/ui-slider examples/widgets/desktop.roc"
	"m5/ui-tree examples/widgets/desktop.roc"
	"m5/ui-table examples/widgets/desktop.roc"
	"m5/ui-look examples/widgets/desktop.roc"
	"m6/windows examples/desktop/windows.roc"
	"m7/quit examples/desktop/windows.roc"
	"m7/quit-exit examples/desktop/counter.roc"
	"queue/fixed tests/desktop/queue/shapes.roc"
	"queue/disabled tests/desktop/queue/shapes.roc"
	"queue/fieldset tests/desktop/queue/fieldset.roc"
	"queue/clips tests/desktop/queue/clips.roc"
	"queue/svg tests/desktop/queue/svg.roc"
	"queue/svg_tpl tests/desktop/queue/svg_tpl/app.roc"
	"queue/focus tests/desktop/queue/focus.roc"
	"queue/effects tests/desktop/queue/effects.roc"
	"queue/body tests/desktop/queue/body.roc"
	"queue/accent tests/desktop/queue/accent.roc"
	"queue/scheme examples/desktop/todos.roc"
	"queue/leave tests/desktop/queue/leave.roc"
	"queue/revive tests/desktop/queue/revive.roc"
	"queue/frames tests/desktop/queue/frames.roc"
	"queue/buttons tests/desktop/queue/buttons.roc"
	"parity/anim/anim_clock tests/parity/anim/anim_desktop.roc"
	"parity/anim/anim_motion tests/parity/anim/anim_desktop.roc"
	"parity/anim/anim_starting tests/parity/anim/anim_desktop.roc"
	"parity/anim/anim_events tests/parity/anim/anim_desktop.roc"
	"parity/anim/anim_mix tests/parity/anim/anim_desktop.roc"
	"parity/anim/anim_timing tests/parity/anim/anim_desktop.roc"
	"parity/dialog/dialog_open tests/parity/dialog/dialog_desktop.roc"
	"parity/dialog/dialog_motion tests/parity/dialog/dialog_desktop.roc"
	"parity/dialog/dialog_revive tests/parity/dialog/dialog_desktop.roc"
	"parity/nest/nest_tops tests/parity/nest/nest_desktop.roc"
	"parity/builtin/builtin_motion tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_revive tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_reduce tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_once tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_custom tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_custom_revive tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_always tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_gen tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_gen_revive tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_gen_reduce tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_gen_flip tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_gen_leave tests/parity/builtin/builtin_desktop.roc"
	"parity/builtin/builtin_gen_back tests/parity/builtin/builtin_desktop.roc"
	"parity/engines/engines_always tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_custom tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_custom_revive tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_flip_leave tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_flip_reduce tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_flip_remove tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_flip_reorder tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_flip_revive tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_glide tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_motion tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_reduce tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_revive tests/parity/engines/engines_desktop.roc"
	"parity/engines/engines_user tests/parity/engines/engines_desktop.roc"
	"parity/flip/flip_reorder tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_leave tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_revive tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_reduce tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_remove tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_batch tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_size tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_delay tests/parity/flip/flip_desktop.roc"
	"parity/flip/flip_own tests/parity/flip/flip_desktop.roc"
	"queue/flip_window tests/desktop/queue/flip_window.roc"
	"parity/ui/ui_popups tests/parity/ui/ui_desktop.roc"
	"parity/ui/ui_dialog tests/parity/ui/ui_desktop.roc"
	"parity/ui/ui_toast tests/parity/ui/ui_desktop.roc"
	"parity/ui/ui_reduce tests/parity/ui/ui_desktop.roc"
	"parity/frame/frame_tween tests/parity/frame/frame_desktop.roc"
	"parity/frame/frame_stop tests/parity/frame/frame_desktop.roc"
	"parity/frame/frame_spring tests/parity/frame/frame_desktop.roc"
	"parity/media/media_mount examples/desktop/scheme.roc"
	"parity/media/media_change examples/desktop/scheme.roc"
	"parity/media/media_hide examples/desktop/scheme.roc"
	"parity/media/media_renew examples/desktop/scheme.roc"
)

# The path of a Blitz script NAME without its extension (.txt, .expected).
script_of() {
	case $1 in
	parity/*) echo "tests/$1" ;;
	*) echo "tests/desktop/$1" ;;
	esac
}

# The M1 task scripts: NAME (script tests/desktop/sched/NAME.txt, golden NAME.expected,
# the DVUI suite's golden tests/dvui/sched/NAME.expected) or NAME:APP when the app is
# tests/desktop/sched/apps/APP.roc of another name.
SCHED=(rules search lists signup scopes crash:scopes mirrors dashboard uploads checks chat ticker notes writers awaits)
# Hole call limits of sched scripts (seed 0, BOINK_SCRIPT_CALLS=1): NAME MAX. The ticker's
# rows are in `Html.scope("@local", ...)` under a pair scope (W6, docs/gpu/blitz-design.md
# 12, "Q12"): 202 calls; with a task node's writes "all" again (the adapter's
# `boink_engine_act_writes` returning ALL for a subscription) 286. 233 is the W6 gate (the
# fingerprint's count before W6).
# rules: 139 calls with the DVUI app's labels (C4h); 902 without them; 160 is the gate.
SCHED_CALLS=("ticker 233" "rules 160")

glue() {
	local dir=$OUT/glue
	rm -rf "$dir"
	mkdir -p "$dir/zig" "$dir/rust"
	"$ROC" glue "$PF/glue/ZigGlue.roc" "$dir/zig" "$PF/main.roc" > "$dir/zig.log" 2>&1 || { cat "$dir/zig.log"; return 1; }
	"$ROC" glue "$PF/glue/RustGlue.roc" "$dir/rust" "$PF/main.roc" > "$dir/rust.log" 2>&1 || { cat "$dir/rust.log"; return 1; }
	if [ "${1:-}" = --check ]; then
		diff -u "$PF/engine/roc_platform_abi.zig" "$dir/zig/roc_platform_abi.zig" &&
			diff -u "$PF/host/src/roc_platform_abi.rs" "$dir/rust/roc_platform_abi.rs" ||
			{ echo "desktop: the glue is stale; run scripts/desktop.sh glue"; return 1; }
		echo "desktop: glue up to date"
	else
		cp "$dir/zig/roc_platform_abi.zig" "$PF/engine/roc_platform_abi.zig"
		cp "$dir/rust/roc_platform_abi.rs" "$PF/host/src/roc_platform_abi.rs"
		echo "desktop: wrote $PF/engine/roc_platform_abi.zig and $PF/host/src/roc_platform_abi.rs"
	fi
}

# The patched Blitz sources (platforms/desktop/patches/blitz/README.md).
BLITZ_URL=https://github.com/DioxusLabs/blitz
BLITZ_PATCHES=$PF/patches/blitz
BLITZ_SRC=$OUT/blitz-src
blitz() {
	anyrender || return 1
	accesskit || return 1
	stylo || return 1
	stylo_atoms || return 1
	local rev want db
	rev=$(sed -n 's/^blitz-dom = { git = "[^"]*", rev = "\([0-9a-f]*\)".*/\1/p' "$PF/host/Cargo.toml")
	[ -n "$rev" ] || { echo "desktop: no Blitz rev in $PF/host/Cargo.toml"; return 1; }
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
		git -C "$BLITZ_SRC" apply --index "$ROOT/$BLITZ_PATCHES/$p" || { echo "desktop: $p does not apply to Blitz $rev"; return 1; }
		git -C "$BLITZ_SRC" -c user.name=boink -c user.email=boink@localhost commit -q -m "$p"
	done
	echo "$want" > "$BLITZ_SRC/.boink-stamp"
	echo "desktop: Blitz $rev with $(wc -l < "$BLITZ_PATCHES/series") patches in $BLITZ_SRC"
}

# A crates.io crate built with a carried patch series (the host's [patch.crates-io]): the
# crate named in PATCHES/source (`name version sha256`; cargo's cache, else
# static.crates.io; SHA-256 checked) unpacked in DIR/NAME with PATCHES/series applied;
# made again when the version or a patch changes. Milestone M7: anyrender_vello
# (platforms/desktop/patches/anyrender/README.md: one GPU device for all windows); desktop
# work queue Q3: accesskit_atspi_common (platforms/desktop/patches/accesskit/README.md:
# expanded, sort and active descendant on AT-SPI); Q4: stylo
# (platforms/desktop/patches/stylo/README.md: `accent-color` for Servo); Q8: stylo_atoms
# (platforms/desktop/patches/stylo_atoms/README.md: the `prefers-reduced-motion` atom).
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
		curl -sSfL -o "$crate" "https://static.crates.io/crates/$name/$name-$ver.crate" || { echo "desktop: cannot download $name $ver"; return 1; }
	fi
	[ "$($SHA256 < "$crate" | cut -c1-64)" = "$sum" ] || { echo "desktop: $crate does not have the SHA-256 in $patches/source"; return 1; }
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
		git -C "$src" apply "$ROOT/$patches/$p" || { echo "desktop: $p does not apply to $name $ver"; return 1; }
	done
	echo "$want" > "$src/.boink-stamp"
	echo "desktop: $name $ver with $(wc -l < "$patches/series") patches in $src"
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
		[ -n "$p" ] && [ -f "$p" ] || { echo "desktop: $f is not in zig's link line" >&2; return 1; }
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
# compiler and linker of every target (platforms/desktop/cross/zigcc.sh, linked as
# <target>-cc and -ar into $OUT/cross/bin); Rust needs only `rustup target add`.
CROSS_TARGETS=${BOINK_CROSS_TARGETS:-x86_64-pc-windows-gnullvm aarch64-apple-darwin x86_64-apple-darwin aarch64-unknown-linux-gnu}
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
	[ -f "$dir/crt2.obj" ] && [ -f "$dir/libmingw32.lib" ] || { echo "desktop: no MinGW runtime in zig's link line" >&2; return 1; }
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
		    ok = d[:2] == b'MZ' and d[struct.unpack_from('<I', d, 0x3c)[0]:][:6] == b'PE\0\0\x64\x86'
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
	local t=$1 rt=$2 dir=$ROOT/.tmp/desktop-crt-x engine args=() nmb=nm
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
		"$ROC" build --target="$rt" --output="$dir/$(basename "$src" .roc).a" "$app" > "$dir/build.log" 2>&1 || { cat "$dir/build.log"; return 1; }
		args+=(--app "$dir/$(basename "$src" .roc).a")
	done
	engine=$(newest "$OUT/cross-target/$t/release/build" libboink_engine.a)
	[ -n "$LLVM_BIN" ] && nmb=$LLVM_BIN/llvm-nm
	python3 -I scripts/desktop-crt.py --roc "$ROC" --format "$(crt_format_of "$t")" --nm "$nmb" --host "$OUT/cross-target/$t/release/libhost.a" --engine "$engine" "${args[@]}"
}

# `scripts/desktop.sh cross [TARGET...]`: per target, the scheduler's unit tests linked
# (boink-sched; the binary waits in $OUT/cross/<target>/ for a run on that OS), the host's
# static library (platforms/desktop/targets/<roc target>/libhost.a), the counter example
# linked by `roc build --target=...` where the toolchain allows it (Windows, AArch64
# Linux), and the compiler-rt check. macOS stops at the final Mach-O link: it needs
# libobjc and the frameworks of Apple's SDK, which is not downloaded; the step checks
# that every symbol left undefined is one of theirs. A target rustup has not installed is
# skipped (exit 77 when all were).
cross() {
	local fails=0 done=0 skipped=0 t rt
	local targets=("$@")
	[ ${#targets[@]} -eq 0 ] && targets=($CROSS_TARGETS)
	blitz
	mkdir -p "$OUT/cross"
	for t in "${targets[@]}"; do
		rt=$(roc_target_of "$t") || { echo "desktop: cross: no Roc target for $t"; fails=$((fails + 1)); continue; }
		if ! target_installed "$t"; then
			echo "desktop: cross $t: skipped (rustup target add $t)"
			skipped=$((skipped + 1))
			continue
		fi
		local out=$OUT/cross/$t log=$OUT/cross/$t.log
		mkdir -p "$out"
		: > "$log"
		echo "desktop: cross $t ($rt)"
		# 1. The scheduler's unit tests, linked for the target.
		if ! (cd "$PF/sched" && with_cross "$t" "$CARGO" test --release -j6 --no-run --target "$t" --message-format=json) > "$out/sched-build.json" 2>> "$log"; then
			echo "desktop: FAIL cross $t: boink-sched tests did not build"; tail -20 "$log"; fails=$((fails + 1)); continue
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
		if ! (cd "$PF/host" && with_cross "$t" "$CARGO" build --release -j6 --target "$t") >> "$log" 2>&1; then
			echo "desktop: FAIL cross $t: the host did not build"; grep -E '^error' -A5 "$log" | head -30; fails=$((fails + 1)); continue
		fi
		mkdir -p "$PF/targets/$rt"
		cp "$OUT/cross-target/$t/release/libhost.a" "$PF/targets/$rt/libhost.a"
		echo "  host: $PF/targets/$rt/libhost.a ($(du -m "$PF/targets/$rt/libhost.a" | cut -f1) MB), boink-sched tests: $(ls "$out" | grep boink-sched-tests || echo none)"
		# 3. The C runtime and an app.
		local dir=$ROOT/.tmp/desktop-cross app exe=$out/counter
		case $t in
		*windows*) mingw_files "$PF/targets/$rt" || { fails=$((fails + 1)); continue; }; exe=$out/counter.exe ;;
		aarch64-unknown-linux-gnu) crt_files "$PF/targets/$rt" aarch64 || { fails=$((fails + 1)); continue; } ;;
		esac
		cross_platform "$dir"
		app=$(cross_app "$dir" examples/desktop/counter.roc)
		rm -f "$exe"
		if "$ROC" build --target="$rt" --output="$exe" "$app" > "$out/roc-build.log" 2>&1; then
			if exe_kind "$exe" "$t"; then
				echo "  counter: linked, $(du -m "$exe" | cut -f1) MB: $exe"
			else
				echo "desktop: FAIL cross $t: $exe is not an executable of $t"; fails=$((fails + 1)); continue
			fi
		else
			case $t in
			*apple-darwin)
				# Without the SDK the link stops at libobjc and the frameworks; nothing else
				# may be missing (macsyms.py classes every external symbol of libhost.a).
				local syms
				if ! grep -q 'undefined symbol: _objc_' "$out/roc-build.log" || ! syms=$(python3 -I "$PF/cross/macsyms.py" "$LLVM_BIN/llvm-nm" "$ROC" "$PF/targets/$rt/libhost.a"); then
					echo "desktop: FAIL cross $t: the link failed for another reason"; printf '%s\n' "${syms:-}"; tail -20 "$out/roc-build.log"; fails=$((fails + 1)); continue
				fi
				echo "  counter: the Mach-O link stops where the SDK starts, as expected: $syms"
				;;
			*) echo "desktop: FAIL cross $t: roc build --target=$rt failed"; tail -20 "$out/roc-build.log"; fails=$((fails + 1)); continue ;;
			esac
		fi
		# 4. compiler-rt and symbol clashes on this target.
		if cross_crt "$t" "$rt" examples/desktop/counter.roc > "$out/crt.log" 2>&1; then
			sed 's/^/  /' "$out/crt.log"
		else
			echo "desktop: FAIL cross $t: the compiler-rt check"; cat "$out/crt.log"; fails=$((fails + 1)); continue
		fi
		done=$((done + 1))
	done
	echo "desktop: cross $done built, $skipped skipped, $fails failed (of ${#targets[@]})"
	[ $fails -eq 0 ] || return 1
	[ $done -gt 0 ] || return 77
}

# `scripts/desktop.sh windows-bundle`: the Windows test bundle (M7), cross-built here for a
# run on a Windows machine (tests/desktop/README-os.md): every app of the Blitz scripts
# (`roc build --target=x64mingw`), the scripts with their expected outputs and goldens,
# the scheduler's unit tests, tests/desktop/windows/run.ps1 (the harness scripts, the
# window smoke checks) and uia-check.ps1 (UI Automation), zipped in
# .tmp/desktop/boink-desktop-windows-tests.zip.
windows_bundle() {
	local t=x86_64-pc-windows-gnullvm rt=x64mingw b=$OUT/windows-bundle dir=$ROOT/.tmp/desktop-cross e src name app built=" "
	cross "$t" || return $?
	rm -rf "$b"
	mkdir -p "$b/bin" "$b/tests/desktop"
	cp "$OUT/cross/$t/boink-sched-tests.exe" "$b/bin/"
	cp tests/desktop/windows/run.ps1 tests/desktop/windows/uia-check.ps1 "$b/"
	: > "$b/ui.list"
	for e in "${UI[@]}"; do
		name=${e%% *} src=${e#* }
		app=$(basename "$(dirname "$src")")-$(basename "$src" .roc)
		case $src in examples/desktop/*) app=$(basename "$src" .roc) ;; esac
		if [ "${built#* $src }" = "$built" ]; then
			"$ROC" build --target=$rt --output="$b/bin/$app.exe" "$(cross_app "$dir" "$src" "$app")" > "$OUT/cross/bundle-$app.log" 2>&1 || { tail -20 "$OUT/cross/bundle-$app.log"; echo "desktop: FAIL windows-bundle: $src did not build"; return 1; }
			built="$built$src "
		fi
		mkdir -p "$b/tests/desktop/$(dirname "$name")"
		cp "$(script_of "$name").txt" "$(script_of "$name").expected" "$b/tests/desktop/$(dirname "$name")/"
		echo "$name $app" >> "$b/ui.list"
	done
	for e in tests/desktop/m*/goldens; do mkdir -p "$b/$e" && cp -R "$e/." "$b/$e/"; done
	python3 -I - "$b" "$OUT/boink-desktop-windows-tests.zip" <<-'PY'
		import os, sys, zipfile
		root, out = sys.argv[1], sys.argv[2]
		with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
		    for d, _, fs in os.walk(root):
		        for f in fs:
		            p = os.path.join(d, f)
		            z.write(p, os.path.join('boink-desktop-windows-tests', os.path.relpath(p, root)))
	PY
	echo "desktop: windows-bundle: $(ls "$b/bin" | wc -l | tr -d ' ') executables, $(wc -l < "$b/ui.list" | tr -d ' ') harness scripts: $OUT/boink-desktop-windows-tests.zip ($(du -m "$OUT/boink-desktop-windows-tests.zip" | cut -f1) MB)"
}

# The dev host (dev mode level 2, docs/gpu/blitz-design.md 12, D3): the host with cargo
# feature `dev` (the engine's `devSwap`, the `dev-specs` watch) in $PF/targets/dev/<rt>/
# with the C runtime of `host`, for the `ops_dev` and `ops_keep_dev` flavors. The same
# target directory as `host` (only the host crate and its engine build again); then the
# plain build again, so target/release/libhost.a stays the plain host.
dev_host() {
	host > /dev/null || return 1
	local dir=$PF/targets/dev/$RT
	(cd "$PF/host" && "$CARGO" build --release -j6 --features dev) >&2 || return 1
	mkdir -p "$dir"
	cp "$CARGO_TARGET_DIR/release/libhost.a" "$dir/libhost.a.tmp"
	(cd "$PF/host" && "$CARGO" build --release -j6) >&2 || return 1
	cmp -s "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a" || { echo "desktop: dev-host: the plain libhost.a changed after the dev build" >&2; return 1; }
	local f
	for f in "$TARGET"/*; do [ "$(basename "$f")" = libhost.a ] || cp -p "$f" "$dir/"; done
	if cmp -s "$dir/libhost.a.tmp" "$dir/libhost.a"; then rm -f "$dir/libhost.a.tmp"; else mv "$dir/libhost.a.tmp" "$dir/libhost.a"; fi
	echo "$ROOT/$dir/libhost.a"
}

# The spec host (docs/BOINK_SPECS.md 6.2, SP3): the host with cargo feature `spec` (the spec
# driver, `--boink-spec FILE`) in $PF/targets/spec/<rt>/ with the C runtime of `host`, and
# $PF/spec.roc, main.roc with that inputs_dir (`--replace-dep` of a spec's app;
# scripts/spec-driver.sh). As `dev_host`: the same target directory, then the plain build
# again, so target/release/libhost.a stays the plain host (its size is the release row).
spec_host() {
	host > /dev/null || return 1
	local dir=$PF/targets/spec/$RT
	(cd "$PF/host" && "$CARGO" build --release -j6 --features spec) >&2 || return 1
	mkdir -p "$dir"
	cp "$CARGO_TARGET_DIR/release/libhost.a" "$dir/libhost.a.tmp"
	(cd "$PF/host" && "$CARGO" build --release -j6) >&2 || return 1
	cmp -s "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a" || { echo "desktop: spec-host: the plain libhost.a changed after the spec build" >&2; return 1; }
	local f
	for f in "$TARGET"/*; do [ "$(basename "$f")" = libhost.a ] || cp -p "$f" "$dir/"; done
	if cmp -s "$dir/libhost.a.tmp" "$dir/libhost.a"; then rm -f "$dir/libhost.a.tmp"; else mv "$dir/libhost.a.tmp" "$dir/libhost.a"; fi
	sed 's#inputs_dir: "targets/"#inputs_dir: "targets/spec/"#' "$PF/main.roc" > "$PF/spec.roc.tmp"
	grep -q 'inputs_dir: "targets/spec/"' "$PF/spec.roc.tmp" || { echo "desktop: spec-host: no inputs_dir in $PF/main.roc" >&2; return 1; }
	if cmp -s "$PF/spec.roc.tmp" "$PF/spec.roc"; then rm -f "$PF/spec.roc.tmp"; else mv "$PF/spec.roc.tmp" "$PF/spec.roc"; fi
	echo "$ROOT/$PF/spec.roc"
}

host() {
	[ -n "$RT" ] || { echo "desktop: no host target for $OS $(uname -m)"; return 1; }
	blitz
	(cd "$PF/host" && "$CARGO" build --release -j6)
	mkdir -p "$TARGET"
	cp "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a"
	# libhost.a defines every hosted function of main.roc (AW2).
	python3 -I scripts/hosted-check.py "$PF/main.roc" "$TARGET/libhost.a"
	case $OS in
	# roc links a glibc executable from the inputs in main.roc only (no -lc).
	Linux) crt_files "$TARGET" "$(uname -m)" ;;
	# roc links with its own libSystem stub; libobjc and the frameworks come from this
	# Mac's SDK (main.roc's arm64mac/x64mac inputs; never shipped).
	Darwin) mac_sdk_stubs "$TARGET" ;;
	esac
	echo "desktop: $TARGET ready"
}

# The .tbd stubs of libobjc, libiconv and the frameworks the host links (rustc
# --print native-static-libs on aarch64-apple-darwin), from the SDK of this Mac.
MAC_FRAMEWORKS="AppKit ApplicationServices Carbon CoreFoundation CoreGraphics CoreText CoreVideo Foundation Metal QuartzCore Security"
mac_sdk_stubs() { # dir
	local dir=$1 sdk f
	sdk=$(xcrun --sdk macosx --show-sdk-path 2> /dev/null) || { echo "desktop: no macOS SDK (xcode-select --install)"; return 1; }
	cp "$sdk/usr/lib/libobjc.tbd" "$sdk/usr/lib/libiconv.tbd" "$dir/"
	for f in $MAC_FRAMEWORKS; do
		cp "$sdk/System/Library/Frameworks/$f.framework/$f.tbd" "$dir/$f.tbd" || { echo "desktop: $f.tbd is not in $sdk"; return 1; }
	done
}

# The flavors of the platform, made from main.roc by `boink flavor` (zig/boink/src/flavor.zig,
# docs/BUILD_FLAVORS.md; gitignored; made again when main.roc changes). The table of
# `boink flavor --list --platform=desktop` gives each file its axes. Each axis requires one
# more value from the app or changes the host:
# - `ops` (docs/gpu/blitz-design.md 12, "Sets and dev mode"): the op list the app's template
#   module emits (`ops`, with the read and write sets of the template, docs/TEMPLATES_DESIGN.md
#   5.10, 5.11) in place of `Template.lower_checked(view)`. The render law and the debug check
#   stay, so `--boink-check` verifies each update that skipped a hole.
# - `keep` (dev mode level 3, docs/DEV-MODEL-KEEP.md 7.1): requires `keep = { save, load }` and
#   calls it from `roc_keep_save` and `roc_keep_load`, which the plain platform stubs.
# - `dev` (dev mode level 2, docs/gpu/blitz-design.md 12, D3): links the dev host in
#   targets/dev/ (`dev_host`). Only with `ops`: ops_dev.roc, ops_keep_dev.roc.
flavor() { # file name without .roc: ops | keep | ops_keep | ops_dev | ops_keep_dev
	local b axes
	b=$(boink_bin) || return 1
	axes=$("$b" flavor --list --platform=desktop | awk -v f="$1.roc" '$1 == f { $1 = ""; print }') || return 1
	axes=$(echo $axes | tr ' ' ,)
	[ -n "$axes" ] || { echo "desktop: no flavor $1 in boink flavor --list --platform=desktop" >&2; return 1; }
	"$b" flavor --platform=desktop --axes="$axes" -o "$PF/$1.roc" "$PF/main.roc" || { echo "desktop: boink flavor did not make $PF/$1.roc" >&2; return 1; }
}
ops_flavor() { flavor ops; }
# Every flavor of the table (main.roc, the row without axes, is the platform itself).
flavors() {
	local b f axes
	b=$(boink_bin) || return 1
	"$b" flavor --list --platform=desktop | while read -r f axes; do
		[ -n "$axes" ] || continue
		flavor "${f%.roc}" && echo "$ROOT/$PF/$f" || return 1
	done
}

# The flavor an app needs (`boink flavor --pick`, without .roc; nothing for the plain
# platform), from the values its header exposes: `ops`; `keep` only with BOINK_DEV_KEEP=1
# (the tests of dev mode level 3: a plain build does not choose keep, docs/BUILD_FLAVORS.md
# S7; `boink dev` stages keep itself). With `dev`: that axis too.
# BOINK_FLAVOR=view: the plain platform for every app.
flavor_of() { # src [dev]
	local axes= b f
	[ "${BOINK_FLAVOR:-ops}" = ops ] || return 0
	grep -qE '^app \[([^]]*[ ,])?ops[],]' "$1" && axes=ops
	if [ "${BOINK_DEV_KEEP:-}" = 1 ] && grep -qE '^app \[([^]]*[ ,])?keep[],]' "$1"; then axes=${axes:+$axes,}keep; fi
	[ -n "$axes" ] || return 0
	[ "${2:-}" != dev ] || axes=$axes,dev
	b=$(boink_bin) || return 1
	f=$("$b" flavor --pick --platform=desktop --axes="$axes") || return 1
	echo "${f%.roc}"
}

# boink (zig/boink): $BOINK, else the repository's zig-out/bin/boink, else built from zig/boink
# into $OUT/boink (its own cache; nothing in the tree). The frontend schemas are modules
# (build.zig addSchemas).
boink_bin() {
	if [ -n "${BOINK:-}" ]; then echo "$BOINK"; return; fi
	if [ -x zig-out/bin/boink ]; then echo "$ROOT/zig-out/bin/boink"; return; fi
	mkdir -p "$OUT/boink/bin" || return 1
	"$ROOT/tools/zig/zig" build-exe --dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink -Mroot="$ROOT/zig/boink/src/main.zig" \
		-Mcore_boink="$ROOT/packages/core/boink.zon" -Mhtml_boink="$ROOT/packages/html/boink.zon" -Mdvui_boink="$ROOT/packages/dvui/boink.zon" -Mmacos_boink="$ROOT/packages/macos/boink.zon" -femit-bin="$OUT/boink/bin/boink" \
		--cache-dir "$OUT/boink/cache" --global-cache-dir "$OUT/zig-global-cache" >&2 || return 1
	echo "$OUT/boink/bin/boink"
}

# The binary of an app: NAME for NAME.roc, DIR-NAME for an app of a template directory;
# NAME-view or DIR-NAME-view for an app with `ops` built with BOINK_FLAVOR=view; -dev
# for an app with `ops` built with BOINK_DEV_HOST=1.
exe_of() { # src
	local src=$1 dir view=
	dir=$(dirname "$src")
	[ "${BOINK_FLAVOR:-ops}" = ops ] || ! grep -qE '^app \[([^]]*[ ,])?ops[],]' "$src" || view=-view
	[ "${BOINK_DEV_HOST:-}" != 1 ] || [ -n "$view" ] || ! grep -qE '^app \[([^]]*[ ,])?ops[],]' "$src" || view=-dev
	if compgen -G "$dir/*.boink" > /dev/null; then
		echo "$OUT/bin/$(basename "$dir")-$(basename "$src" .roc)$view"
	else
		echo "$OUT/bin/$(basename "$src" .roc)$view"
	fi
}

# Build an app. A directory with .boink templates is built by boink (docs/TEMPLATES_DESIGN.md 6);
# an app that exposes `ops` (a template app, or ops written by hand) gets the `ops` flavor,
# unless BOINK_FLAVOR=view (the plain platform: `Template.lower_checked(view)`, every set "all").
# BOINK_DEV_KEEP=1: an app that exposes `keep` gets `keep` or `ops_keep` (flavor_of).
# BOINK_DEV_HOST=1: an app with `ops` gets `ops_dev` (`ops_keep_dev` with BOINK_DEV_KEEP=1).
build_app() { # src -> prints the binary path
	local src=$1 exe log cmd=() extra=()
	exe=$(exe_of "$src")
	log=$OUT/build-$(basename "$exe").log
	mkdir -p "$OUT/bin"
	rm -f "$exe"
	cmd=("$ROC" build)
	if compgen -G "$(dirname "$src")/*.boink" > /dev/null; then
		cmd=("$(boink_bin)" build --roc="$ROC")
	fi
	local f
	f=$(flavor_of "$src") || return 1
	case "${BOINK_DEV_HOST:-}-$f" in
	1-ops | 1-ops_keep)
		f=$(flavor_of "$src" dev) || return 1
		dev_host > /dev/null || return 1
		;;
	esac
	if [ -n "$f" ]; then
		flavor "$f" || return 1
		extra=(--replace-dep ./platforms/desktop/main.roc "./platforms/desktop/$f.roc")
	fi
	"${cmd[@]}" ${extra[@]+"${extra[@]}"} --output="$exe" "$src" > "$log" 2>&1 || { cat "$log" >&2; return 1; }
	[ -x "$exe" ] || { cat "$log" >&2; echo "desktop: $src: no binary" >&2; return 1; }
	echo "$exe"
}

# The Zig engine the plain host links: its build script's out dir, as cargo names it (the
# `dev` and `spec` hosts have their own, so the newest engine need not be the plain host's).
plain_engine() {
	(cd "$PF/host" && "$CARGO" build --release -j6 --message-format=json 2> /dev/null) | python3 -I -c 'import json, os, sys
dirs = [m["out_dir"] for m in map(json.loads, sys.stdin) if m.get("reason") == "build-script-executed" and "#boink-desktop-host@" in m["package_id"]]
assert dirs, "no build script output of the host"
print(os.path.join(dirs[-1], "libboink_engine.a"))'
}

# The compiler-rt check (scripts/desktop-crt.py): no global symbol defined strong by two of
# the Roc app and builtins, the Zig engine and Rust. The app object comes from a copy of the
# platform whose x64glibc target is `output: Archive` (roc keeps no object of an Exe build),
# in .tmp/desktop-crt/ (two levels deep, like platforms/desktop, so the package paths hold).
crt() { # app sources...; the linked binaries are $OUT/bin/<name>
	local dir=$ROOT/.tmp/desktop-crt engine args=()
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
		"$ROC" build --output="$dir/$name.a" "$dir/$name.roc" > "$dir/$name.log" 2>&1 || { cat "$dir/$name.log"; return 1; }
		args+=(--app "$dir/$name.a" --bin "$OUT/bin/$name")
	done
	engine=$(plain_engine) || return 1
	local fmt nmb=nm
	fmt=$(crt_format_of "$NATIVE")
	case $fmt in elf-x86_64) ;; *) nmb=$LLVM_BIN/llvm-nm ;; esac
	python3 -I scripts/desktop-crt.py --roc "$ROC" --format "$fmt" --nm "$nmb" --host "$CARGO_TARGET_DIR/release/libhost.a" --engine "$engine" "${args[@]}"
}

# The head of `test` (sub-command unit): host, the unit tests, the glue check, the M0 apps'
# scripts and the compiler-rt check. Sets UNIT_FAILS (a failing build or unit test exits).
unit_tests() {
	host
	echo "desktop: zig test of the op buffer"
	tools/zig/zig test "$PF/engine/ops.zig" --cache-dir "$OUT/zig-cache" --global-cache-dir "$OUT/zig-global-cache"
	echo "desktop: cargo test of the host"
	(cd "$PF/host" && "$CARGO" test --release -j6)
	echo "desktop: cargo test of the scheduler (boink-sched)"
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
			echo "desktop: FAIL $1 with $2 (exit $code)"
			cat "$got" "$got.err"
			UNIT_FAILS=$((UNIT_FAILS + 1))
		elif ! diff -u "$3" "$got"; then
			echo "desktop: FAIL $1: the output differs from $3 (scripts/desktop.sh bless rewrites it)"
			UNIT_FAILS=$((UNIT_FAILS + 1))
		else
			echo "desktop: pass $1 ($(grep -c '^> ' "$got") steps; $(tail -1 "$got" | sed 's/^> //'))"
		fi
	done
	crt "${srcs[@]}" || UNIT_FAILS=$((UNIT_FAILS + 1))
}

test_all() {
	unit_tests
	local fails=$UNIT_FAILS
	sched || fails=$((fails + 1))
	fiberpf || fails=$((fails + 1))
	scripted || fails=$((fails + 1))
	ui || fails=$((fails + 1))
	sets || fails=$((fails + 1))
	allocs || fails=$((fails + 1))
	dev_test || fails=$((fails + 1))
	net || fails=$((fails + 1))
	real || fails=$((fails + 1))
	[ $fails -eq 0 ] && echo "desktop: all passed"
	[ $fails -eq 0 ]
}

sched_exe() { # app name -> prints the binary path (built once per run)
	local app=$1 exe=$OUT/sched/bin/$1
	mkdir -p "$OUT/sched/bin"
	if [ ! -x "$exe" ] || [ -z "${SCHED_BUILT:-}" ] || ! grep -qx "$app" "$SCHED_BUILT"; then
		rm -f "$exe"
		"$ROC" build --output="$exe" "tests/desktop/sched/apps/$app.roc" > "$OUT/sched/build-$app.log" 2>&1 || { cat "$OUT/sched/build-$app.log" >&2; return 1; }
		[ -n "${SCHED_BUILT:-}" ] && echo "$app" >> "$SCHED_BUILT"
	fi
	echo "$exe"
}

sched() { # names (default: all)
	local names=("$@") fails=0 pass=0
	[ ${#names[@]} -eq 0 ] && names=("${SCHED[@]}")
	export SCHED_BUILT=$OUT/sched/built.$$
	mkdir -p "$OUT/sched"
	: > "$SCHED_BUILT"
	for entry in "${names[@]}"; do
		local name=${entry%%:*} app=${entry#*:}
		if [ "$name" = "$entry" ]; then
			app=$name
			for e in "${SCHED[@]}"; do [ "${e%%:*}" = "$name" ] && app=${e#*:}; done
		fi
		local exe
		if ! exe=$(sched_exe "$app"); then
			echo "desktop: FAIL sched $name: the app did not build"
			fails=$((fails + 1))
			continue
		fi
		if sh tests/desktop/sched/run.sh "$exe" "tests/desktop/sched/$name.txt" "tests/desktop/sched/$name.expected" "$name" "tests/dvui/sched/$name.expected"; then
			pass=$((pass + 1))
		else
			fails=$((fails + 1))
		fi
		local e max calls
		for e in "${SCHED_CALLS[@]}"; do
			[ "${e%% *}" = "$name" ] || continue
			max=${e#* }
			calls=$(BOINK_SIM_SEED=0 BOINK_SCRIPT_CALLS=1 timeout 60 "$exe" --script "tests/desktop/sched/$name.txt" 2>&1 > /dev/null | sed -n 's/^\[host\] calls \([0-9]*\)$/\1/p')
			if [ -n "$calls" ] && [ "$calls" -le "$max" ]; then
				echo "$name: $calls hole calls (limit $max)"
			else
				echo "desktop: FAIL sched $name: ${calls:-no} hole calls, the limit is $max (SCHED_CALLS)"
				fails=$((fails + 1))
			fi
		done
	done
	if [ $# -eq 0 ]; then
		# Real mode (wall clock, timers, routed requests): steps only, no trace in the output.
		local exe got=$OUT/sched/search-real.out code=0
		exe=$(sched_exe search) || return 1
		timeout 60 "$exe" --script tests/desktop/sched/search-real.txt > "$got" 2> "$got.err" || code=$?
		if [ $code -eq 0 ] && cmp -s "$got" tests/desktop/sched/search-real.expected; then
			echo "search-real: real mode, output equal"
			pass=$((pass + 1))
		else
			echo "desktop: FAIL sched search-real (exit $code)"
			diff tests/desktop/sched/search-real.expected "$got" | head -20
			head -10 "$got.err"
			fails=$((fails + 1))
		fi
		names+=(search-real)
	fi
	rm -f "$SCHED_BUILT"
	echo "desktop: sched $pass passed, $fails failed (of ${#names[@]})"
	[ $fails -eq 0 ]
}

bless_sched() {
	export SCHED_BUILT=$OUT/sched/built.$$
	mkdir -p "$OUT/sched"
	: > "$SCHED_BUILT"
	for name in "$@"; do
		local app=$name exe
		for e in "${SCHED[@]}"; do [ "${e%%:*}" = "$name" ] && app=${e#*:}; done
		exe=$(sched_exe "$app")
		BOINK_SIM_SEED=0 timeout 60 "$exe" --script "tests/desktop/sched/$name.txt" > "tests/desktop/sched/$name.expected" || echo "desktop: $name exited $? (check tests/desktop/sched/$name.expected)"
		echo "desktop: wrote tests/desktop/sched/$name.expected"
	done
	rm -f "$SCHED_BUILT"
}

# The fiber test platform (tests/desktop/fiberpf, a port of tests/dvui/fiberpf): the Roc
# app at --opt speed and dev, a Rust host on boink-sched per build, then the runs of the
# DVUI suite with their expected exit codes (3: the host's controlled fatal exit).
fiberpf() {
	local dir=$OUT/fiberpf fails=0 runs=0
	rm -rf "$dir/stage"
	mkdir -p "$dir/stage"
	cp tests/desktop/fiberpf/app.roc "$dir/stage/"
	cp -r tests/desktop/fiberpf/pf "$dir/stage/"
	python3 -I tests/desktop/fiberpf/genbig.py 1024 "$dir/stage/Big.roc"
	for opt in speed dev; do
		"$ROC" build --target="$RT" --opt=$opt --output="$dir/app-$opt.a" "$dir/stage/app.roc" > "$dir/build-$opt.log" 2>&1 || { cat "$dir/build-$opt.log"; return 1; }
		(cd tests/desktop/fiberpf/host && FIBERPF_APP="$dir/app-$opt.a" CARGO_TARGET_DIR="$dir/target-$opt" "$CARGO" build --release -j6 -q)
		local exe=$dir/target-$opt/release/fiberpf
		local seven=0 host4096=3
		[ $opt = speed ] && seven=200
		# Without the canary, where an overflow lands depends on the frame layout: with a
		# 4 MiB stack it lands inside malloc (in_host set: the controlled fatal exit 3) at
		# --opt speed, in Roc code (the task is abandoned, exit 0) at --opt dev on this host.
		[ $opt = dev ] && host4096="0|3"
		for spec in "1 1 0:0" "4 1 0:0" "6 1 0:0" "7 1 $seven:0" "2 1 0:0" "2 0 0:0" "3 1 0:0" "3 0 0:0" "5 1 0:0" "5 1 0:0" "5 1 0:0" "5 0 0 4096:$host4096" "5 0 0:0|3"; do
			local args=${spec%%:*} want=${spec#*:} code=0
			runs=$((runs + 1))
			timeout 60 "$exe" $args > "$dir/out" 2>&1 || code=$?
			if ! echo "$code" | grep -qxE "$want"; then
				echo "desktop: FAIL fiberpf --opt=$opt $args: exit $code, expected $want"
				tail -5 "$dir/out"
				fails=$((fails + 1))
			fi
		done
	done
	echo "desktop: fiberpf $((runs - fails)) of $runs runs passed"
	[ $fails -eq 0 ]
}

scripted() {
	tests/desktop/scripted/run.sh "$ROC" "$OUT/scripted"
}

# Milestone M4: the real IO suite. The CLI ports and the sched apps, built into one directory.
REAL_APPS=(stdio lines tool fsprobe wsprobe)
REAL_SCHED=(dashboard search uploads checks signup chat ticker)
real() {
	local dir=$OUT/real/bin a
	mkdir -p "$dir"
	for a in "${REAL_APPS[@]}"; do
		rm -f "$dir/$a"
		"$ROC" build --output="$dir/$a" "tests/desktop/real/apps/$a.roc" > "$OUT/real/build-$a.log" 2>&1 || { cat "$OUT/real/build-$a.log"; echo "desktop: FAIL real: $a did not build"; return 1; }
	done
	for a in "${REAL_SCHED[@]}"; do
		rm -f "$dir/$a"
		"$ROC" build --output="$dir/$a" "tests/desktop/sched/apps/$a.roc" > "$OUT/real/build-$a.log" 2>&1 || { cat "$OUT/real/build-$a.log"; echo "desktop: FAIL real: $a did not build"; return 1; }
	done
	sh tests/desktop/real/run.sh "$dir"
}

net() {
	sh tests/desktop/net/run.sh "$CARGO"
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
		[ -n "$src" ] || { echo "desktop: no Blitz script $name"; return 2; }
		base=$(script_of "$name")
		got=$OUT/ui/${name//\//-}.out
		exe=$(exe_of "$src")
		if [ "${built#* $src }" = "$built" ]; then
			exe=$(build_app "$src") || { echo "desktop: FAIL ui $name: $src did not build"; fails=$((fails + 1)); continue; }
			built="$built$src "
		fi
		[ -n "${BLESS:-}" ] && env=(BOINK_BLESS=1)
		# ${a[@]+...}: an empty array under set -u is an error in bash 3.2 (macOS).
		env ${env[@]+"${env[@]}"} BOINK_ACTUAL_DIR="$OUT/ui/actual" timeout 120 "$exe" --boink-check --boink-ui "$base.txt" > "$got" 2> "$got.err" || code=$?
		list+=("$name")
		if [ -n "${BLESS:-}" ]; then
			cp "$got" "$base.expected"
			echo "desktop: wrote $base.expected (exit $code)"
			[ $code -eq 0 ] || { grep FAIL "$got" | head -10; fails=$((fails + 1)); }
		elif [ $code -ne 0 ]; then
			echo "desktop: FAIL ui $name (exit $code)"
			grep -A8 FAIL "$got" | head -24
			tail -5 "$got.err"
			fails=$((fails + 1))
		elif ! diff -u "$base.expected" "$got"; then
			echo "desktop: FAIL ui $name: the output differs from $base.expected (scripts/desktop.sh bless rewrites it)"
			fails=$((fails + 1))
		else
			echo "desktop: pass ui $name ($(grep -c '^> ' "$got") steps, $(grep -c '^  ' "$got") events, $(grep -c '^> expect \(rects\|pixels\)' "$got") goldens)"
			pass=$((pass + 1))
		fi
	done
	echo "desktop: ui $pass passed, $fails failed (of ${#list[@]})"
	[ $fails -eq 0 ]
}

# The read and write sets on the desktop (docs/gpu/blitz-design.md 12, "Sets and dev mode"):
# TodoMVC from a template (examples/desktop/todomvc_tpl) on the `ops` flavor (the op list
# with the sets) and on the plain platform (BOINK_FLAVOR=view: `Template.lower_checked(view)`,
# every set "all"), both under the debug check with tests/desktop/sets/todomvc.txt. The DOM
# after each step must be the same, the hole calls with the sets fewer; then the mutant
# (tests/desktop/sets/mutant.roc: every hole claims to read only field 0) must fail with a
# broken read set. Last, the label scope probe (tests/desktop/sets/labels.roc): op 7 n 1 is a
# plain scope since W1 (becdb64), so a write in `settings` refreshes `settings.theme`.
sets() {
	local dir=$OUT/sets app=examples/desktop/todomvc_tpl/app.roc script=tests/desktop/sets/todomvc.txt fails=0 f exe code
	mkdir -p "$dir"
	for f in ops view; do
		exe=$(BOINK_FLAVOR=$f build_app "$app") || { echo "desktop: FAIL sets: $app did not build ($f)"; return 1; }
		code=0
		BOINK_ALLOC_TAG=$f BOINK_UI_TRACE="$dir/$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/$f.out" 2> "$dir/$f.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "desktop: FAIL sets: the $f flavor (exit $code)"
			grep -A3 FAIL "$dir/$f.out" | head -20
			fails=$((fails + 1))
		fi
	done
	if ! diff <(grep -v '^calls ' "$dir/view.trace") <(grep -v '^calls ' "$dir/ops.trace") > "$dir/dom.diff"; then
		echo "desktop: FAIL sets: the DOM differs between the flavors after a step"
		head -20 "$dir/dom.diff"
		fails=$((fails + 1))
	fi
	local with without steps
	without=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/view.trace")
	with=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/ops.trace")
	steps=$(grep -c '^> ' "$dir/ops.trace")
	if [ "$with" -ge "$without" ]; then
		echo "desktop: FAIL sets: hole calls with the sets ($with) are not below those without ($without)"
		fails=$((fails + 1))
	fi
	echo "desktop: sets: TodoMVC template, $steps steps, the same DOM after each; hole calls without sets $without, with sets $with ($(( (with - without) * 100 / without ))%)"
	# The mutant: next to a copy of the template (a directory as deep as the test's, so
	# its relative paths hold).
	local m=$OUT/sets-mutant
	rm -rf "$m"
	mkdir -p "$m"
	cp examples/desktop/todomvc_tpl/TodoMvc.boink tests/desktop/sets/mutant.roc "$m/"
	exe=$(build_app "$m/mutant.roc") || { echo "desktop: FAIL sets: the mutant did not build"; return 1; }
	code=0
	BOINK_ALLOC_TAG=ops timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/mutant.out" 2> "$dir/mutant.err" || code=$?
	if [ $code -ne 0 ] && grep -q 'FAIL check: broken promise: read set' "$dir/mutant.out"; then
		echo "desktop: sets: the mutant with wrong read sets fails: $(grep -m1 'FAIL check: broken promise: read set' "$dir/mutant.out" | sed 's/^FAIL check: //' | cut -c1-150)"
	else
		echo "desktop: FAIL sets: the mutant with wrong read sets was not caught (exit $code)"
		grep FAIL "$dir/mutant.out" | head -5
		fails=$((fails + 1))
	fi
	# Op 7 `n` 1 (a label scope, WRITES 3.1) is a plain scope since W1 (becdb64); before,
	# the shared engine made every op 7 a keyed scope (op 7 `n` 0, the `focus_keyed` that
	# W6 removed). A gate.
	exe=$(build_app tests/desktop/sets/labels.roc) || { echo "desktop: FAIL sets: tests/desktop/sets/labels.roc did not build"; return 1; }
	code=0
	timeout 60 "$exe" --boink-check --boink-ui tests/desktop/sets/labels.txt > "$dir/labels.out" 2> "$dir/labels.err" || code=$?
	if [ $code -eq 0 ]; then
		echo "desktop: sets: op 7 n 1 (a label scope) acts as a plain scope"
	else
		echo "desktop: FAIL sets: op 7 n 1 (a label scope) must be a plain scope (W1, becdb64): $(grep -m1 'FAIL check:' "$dir/labels.out" | sed 's/^FAIL check: //' | cut -c1-140)"
		fails=$((fails + 1))
	fi
	# W6 item labels (WRITES 3.7): the todos toggle writes `[].done`, which keeps the list;
	# a mutant whose toggle also renames its todo (a key) must fail with "item label".
	local im=$OUT/sets-item
	rm -rf "$im"
	mkdir -p "$im"
	sed -e 's#"\.\./\.\./#"../../../#g' -e 's/{ \.\.t, done: v == "true" })\.writes("\[\]\.done")/{ ..t, done: v == "true", id: "${t.id}x" }).writes("[].done")/' examples/desktop/todos.roc > "$im/todos.roc"
	cp examples/desktop/tw.css "$im/"
	if ! grep -q 'id: "${t.id}x"' "$im/todos.roc"; then
		echo "desktop: FAIL sets: the item label mutant was not made (examples/desktop/todos.roc changed)"
		fails=$((fails + 1))
	elif ! exe=$(build_app "$im/todos.roc"); then
		echo "desktop: FAIL sets: the item label mutant did not build"
		fails=$((fails + 1))
	else
		code=0
		timeout 120 "$exe" --boink-check --boink-ui tests/desktop/m3/todos.txt > "$im/todos.out" 2> "$im/todos.err" || code=$?
		if [ $code -ne 0 ] && grep -q '^FAIL check: broken promise: item label' "$im/todos.out"; then
			echo "desktop: sets: the item label mutant fails: $(grep -m1 '^FAIL check: broken promise: item label' "$im/todos.out" | sed 's/^FAIL check: //' | cut -c1-160)"
		else
			echo "desktop: FAIL sets: the item label mutant (a toggle under \`[].done\` that changes a key) was not caught (exit $code)"
			grep FAIL "$im/todos.out" | head -5
			fails=$((fails + 1))
		fi
	fi
	scopes || fails=$((fails + 1))
	edits || fails=$((fails + 1))
	[ $fails -eq 0 ]
}

# WRITES W2 on the plain platform (docs/gpu/blitz-design.md 12, "W2"): tests/desktop/sets/
# scopes.roc, an L3 view with label scopes (`Html.scope`) and write labels (`.writes`),
# lowered by `Template.lower_checked`, under the debug check with tests/desktop/sets/
# scopes.txt. Gates: the clicks on handlers with `.writes` arrive (the ON op gives the DOM
# the event alone, engine.zig `Native.on`); a task started by such a handler is named by
# the event alone (`[on click]`, engine.zig `runAct`); the same view without labels (the
# bodies of `scope` and `writes` replaced) gives the same DOM after each step with more
# hole calls, in all and in the steps where the Load reply and the Run task write (their
# write set is the label scope of their handler, kept with the task: tasks.rs); the mutant
# whose Load scope misses the `loads` its reply writes fails with a broken read set.
scopes() {
	local dir=$OUT/sets m=$OUT/sets-scopes src=tests/desktop/sets/scopes.roc script=tests/desktop/sets/scopes.txt fails=0 exe code
	mkdir -p "$dir"
	rm -rf "$m"
	mkdir -p "$m"
	# Copies one directory as deep as the test's, so the package paths hold.
	sed -e 's/^scope = |labels, v| Html.scope(labels, v)$/scope = |_labels, v| v/' \
		-e 's/^writes = |a, labels| a.writes(labels)$/writes = |a, _labels| a/' "$src" > "$m/scopes_plain.roc"
	sed -e 's/^				"status loads",$/				"status",/' "$src" > "$m/scopes_mutant.roc"
	if grep -q 'Html.scope(labels' "$m/scopes_plain.roc" || grep -q 'a.writes(labels)' "$m/scopes_plain.roc" || grep -q '^				"status loads",$' "$m/scopes_mutant.roc"; then
		echo "desktop: FAIL sets: the copies of $src were not made ($src changed: update scopes in scripts/desktop.sh)"
		return 1
	fi
	local f
	for f in scopes scopes_plain; do
		if [ $f = scopes ]; then exe=$(build_app "$src"); else exe=$(build_app "$m/$f.roc"); fi || { echo "desktop: FAIL sets: $f did not build"; return 1; }
		code=0
		BOINK_TRACE=1 BOINK_UI_TRACE="$dir/$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/$f.out" 2> "$dir/$f.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "desktop: FAIL sets: $f with $script (exit $code)"
			grep -A3 FAIL "$dir/$f.out" | head -20
			fails=$((fails + 1))
		fi
	done
	if ! grep -q 't1 start \[on click\]$' "$dir/scopes.err"; then
		echo "desktop: FAIL sets: the task of the Load handler is not named by its event alone: $(grep -m1 ' t1 start ' "$dir/scopes.err")"
		fails=$((fails + 1))
	fi
	if ! diff <(grep -v '^calls ' "$dir/scopes_plain.trace") <(grep -v '^calls ' "$dir/scopes.trace") > "$dir/scopes-dom.diff"; then
		echo "desktop: FAIL sets: scopes: the DOM differs with and without labels after a step"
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
		echo "desktop: FAIL sets: scopes: hole calls with labels ($with; replies and task writes $rwith) are not below those without ($without; $rwithout)"
		fails=$((fails + 1))
	fi
	echo "desktop: sets: scopes (L3, WRITES W2), $(grep -c '^> ' "$dir/scopes.trace") steps: hole calls without labels $without, with labels $with; in the reply and task write steps $rwithout -> $rwith; $(grep -m1 'labels:' "$dir/scopes.out" | sed 's/^ *//')"
	exe=$(build_app "$m/scopes_mutant.roc") || { echo "desktop: FAIL sets: scopes_mutant did not build"; return 1; }
	code=0
	timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/scopes_mutant.out" 2> "$dir/scopes_mutant.err" || code=$?
	if [ $code -ne 0 ] && grep -q 'FAIL check: broken promise: read set: after the "task write"' "$dir/scopes_mutant.out"; then
		echo "desktop: sets: the scopes mutant (a reply writes outside its scope's labels) fails: $(grep -m1 'FAIL check: broken promise: read set' "$dir/scopes_mutant.out" | sed 's/^FAIL check: //' | cut -c1-150)"
	else
		echo "desktop: FAIL sets: the scopes mutant (a reply writes outside its scope's labels) was not caught (exit $code)"
		grep FAIL "$dir/scopes_mutant.out" | head -5
		fails=$((fails + 1))
	fi
	[ $fails -eq 0 ]
}

# Edit reports on the desktop (WRITES W5, docs/gpu/blitz-design.md 12, "Q9"):
# tests/desktop/sets/edits.roc with tests/desktop/sets/edits.txt under the debug check on
# the plain platform. A handler's `Ctx.edit!` (say! kind 10) reaches the engine through
# `Host.edit!` and `roc_edit` (hosted.rs) during the act, so the refresh applies the
# report: the script's `expect delta` lines bound the hole and keys calls of the applied
# steps, and its `allocs` lines the Roc allocations of swap, remove and append
# (tests/desktop/alloc_limits.txt). Then the same app with `rows` named without `=`
# (no report applies) runs the script without its `expect delta` lines, allocations
# recorded, not checked: the DOM after each step must be the same; per step, the applied
# reports call fewer holes, the report past the end (`past`) as many, and `twostep` (an
# applied append, then a removal that does not fit) one more, the append's range keys
# call. Last the mutant platform whose `say!` drops kind 10 (the wiring removed,
# $PF/edits_mutant.roc, gitignored) must fail the script on its `expect delta` lines.
edits() {
	local dir=$OUT/edits m=$OUT/sets-edits src=tests/desktop/sets/edits.roc script=tests/desktop/sets/edits.txt fails=0 exe code
	rm -rf "$dir" "$m"
	mkdir -p "$dir" "$m"
	# Copies one directory as deep as the test's, so the package paths hold.
	sed -e 's/\.writes("=rows/.writes("rows/' "$src" > "$m/edits_plain.roc"
	cp "$src" "$m/edits_mutant.roc"
	sed -e '/^expect delta /d' "$script" > "$dir/plain.txt"
	if grep -q '"=rows' "$m/edits_plain.roc" || ! grep -q '"rows' "$m/edits_plain.roc"; then
		echo "desktop: FAIL edits: the copy without reports was not made ($src changed: update edits in scripts/desktop.sh)"
		return 1
	fi
	exe=$(build_app "$src") || { echo "desktop: FAIL edits: $src did not build"; return 1; }
	code=0
	BOINK_ALLOC_TAG=reports BOINK_UI_TRACE="$dir/reports.trace" timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/reports.out" 2> "$dir/reports.err" || code=$?
	if [ $code -ne 0 ]; then
		echo "desktop: FAIL edits: $src with $script (exit $code)"
		grep -A3 FAIL "$dir/reports.out" | cut -c1-200 | head -20
		fails=$((fails + 1))
	fi
	exe=$(build_app "$m/edits_plain.roc") || { echo "desktop: FAIL edits: the copy without reports did not build"; return 1; }
	code=0
	ALLOC_RECORD=1 BOINK_ALLOC_LIMITS=tests/desktop/alloc_limits.txt BOINK_ALLOC_TAG=plain BOINK_UI_TRACE="$dir/plain.trace" timeout 120 "$exe" --boink-check --boink-ui "$dir/plain.txt" > "$dir/plain.out" 2> "$dir/plain.err" || code=$?
	if [ $code -ne 0 ]; then
		echo "desktop: FAIL edits: the copy without reports (exit $code)"
		grep -A3 FAIL "$dir/plain.out" | cut -c1-200 | head -20
		fails=$((fails + 1))
	fi
	# The steps and DOM of both, without the `expect delta` steps the copy does not run.
	local canon
	canon() { awk '/^> /{skip = ($2 == "expect" && $3 == "delta")} !skip && !/^calls /' "$1"; }
	if ! diff <(canon "$dir/plain.trace") <(canon "$dir/reports.trace") > "$dir/dom.diff"; then
		echo "desktop: FAIL edits: the DOM differs with and without reports after a step"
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
		past) [ "$with" -eq "$without" ] || { echo "desktop: FAIL edits: $step (a report that does not fit) made $with calls, $without without reports"; bad=1; } ;;
		twostep) [ "$with" -eq $((without + 1)) ] || { echo "desktop: FAIL edits: $step (an applied append, then a report that does not fit) made $with calls, not $without + 1 (the append's range keys call)"; bad=1; } ;;
		*) [ "$with" -lt "$without" ] || { echo "desktop: FAIL edits: $step made $with calls with its report, $without without"; bad=1; } ;;
		esac
		summary+=" $step $without->$with,"
	done < <(paste -d ' ' <(per "$dir/reports.trace") <(per "$dir/plain.trace" | cut -d ' ' -f 2))
	[ $bad -eq 0 ] || fails=$((fails + 1))
	echo "desktop: edits (WRITES W5), $(grep -c '^> ' "$dir/reports.trace") steps, the same DOM without reports; hole and keys calls per click without -> with reports:${summary%,}"
	local k a b
	for k in swap remove append; do
		a=$(sed -n "s#^alloc-limit plain/.*\.$k \([0-9]*\) \([0-9]*\)\$#\1 calls, \2 bytes#p" "$dir/plain.err")
		b=$(sed -n "s#^\[alloc\] reports/sets/edits\.$k: \([0-9]*\) calls, \([0-9]*\) bytes.*#\1 calls, \2 bytes#p" "$dir/reports.err")
		echo "desktop: edits: Roc allocations of $k without -> with its report: $a -> $b"
	done
	# The mutant platform: kind 10 does not reach the host.
	python3 -I - "$PF/main.roc" "$PF/edits_mutant.roc" <<-'PY' || return 1
		import sys
		s = open(sys.argv[1]).read()
		old = "\t\t\t10 => Host.edit!(a, b)\n"
		if s.count(old) != 1:
		    sys.exit("desktop: FAIL edits: main.roc changed: update the mutant in scripts/desktop.sh")
		open(sys.argv[2], "w").write("# Generated by scripts/desktop.sh edits: say! kind 10 dropped (a mutant).\n" + s.replace(old, "\t\t\t10 => {}\n"))
	PY
	exe=$OUT/bin/edits_mutant
	rm -f "$exe"
	"$ROC" build --replace-dep ./platforms/desktop/main.roc ./platforms/desktop/edits_mutant.roc --output="$exe" "$m/edits_mutant.roc" > "$dir/mutant-build.log" 2>&1 || { cat "$dir/mutant-build.log"; echo "desktop: FAIL edits: the mutant did not build"; return 1; }
	code=0
	BOINK_ALLOC_TAG=reports timeout 120 "$exe" --boink-check --boink-ui "$script" > "$dir/mutant.out" 2> "$dir/mutant.err" || code=$?
	if [ $code -ne 0 ] && grep -q '^FAIL check: broken promise: read set' "$dir/mutant.out"; then
		echo "desktop: edits: the mutant without kind 10 fails ($(grep -c '^FAIL' "$dir/mutant.out") failures; the rows stay as they were, as the handlers promise reports): $(grep -m1 '^FAIL check: broken promise' "$dir/mutant.out" | sed 's/^FAIL check: //' | cut -c1-140)"
	else
		echo "desktop: FAIL edits: the mutant without kind 10 was not caught (exit $code)"
		grep FAIL "$dir/mutant.out" | cut -c1-200 | head -5
		fails=$((fails + 1))
	fi
	[ $fails -eq 0 ]
}

# The allocation gate on the desktop (docs/TEMPLATES_DESIGN.md 12.3; docs/gpu/blitz-design.md
# 12, "Allocation gate, patch tests, SDK ops flavor, dev quit file"). The harness line
# `allocs NAME` checks the Roc allocation calls and requested bytes of the last update
# against tests/desktop/alloc_limits.txt; ui and sets run the scripts that have such lines.
# Here: a mutant of examples/desktop/todos.roc whose `left` copies the list first (one more
# allocation in each update that calls it) must fail m3/todos on its limits alone.
# ALLOC_RECORD=1: run the scripts with `allocs` lines and print their measured lines.
ALLOC_UI=(m3/todos m5/biglist perf/keys)
allocs() {
	local n
	if [ "${ALLOC_RECORD:-}" = 1 ]; then
		ui "${ALLOC_UI[@]}" > "$OUT/allocs-record-ui.log" 2>&1 || echo "desktop: allocs: ui failed (see $OUT/allocs-record-ui.log)" >&2
		sets > "$OUT/allocs-record-sets.log" 2>&1 || echo "desktop: allocs: sets failed (see $OUT/allocs-record-sets.log)" >&2
		for n in "${ALLOC_UI[@]}"; do grep -h '^alloc-limit ' "$OUT/ui/${n//\//-}.out.err"; done
		grep -h '^alloc-limit ' "$OUT/sets/ops.err" "$OUT/sets/view.err" "$OUT/edits/reports.err"
		return 0
	fi
	local m=$OUT/allocs-mutant exe code=0
	rm -rf "$m"
	mkdir -p "$m"
	# One directory deeper than examples/desktop: the package paths get one more `../`.
	sed -e 's#"\.\./\.\./#"../../../#g' -e 's/^left = |m| m\.todos\.keep_if/left = |m| m.todos.map(|t| t).keep_if/' examples/desktop/todos.roc > "$m/todos.roc"
	cp examples/desktop/tw.css "$m/"
	grep -q 'map(|t| t)' "$m/todos.roc" || { echo "desktop: FAIL allocs: the mutant was not made (examples/desktop/todos.roc changed)"; return 1; }
	exe=$(build_app "$m/todos.roc") || { echo "desktop: FAIL allocs: the mutant did not build"; return 1; }
	timeout 120 "$exe" --boink-check --boink-ui tests/desktop/m3/todos.txt > "$m/todos.out" 2> "$m/todos.err" || code=$?
	if [ $code -ne 0 ] && grep -q '^FAIL allocs ' "$m/todos.out" && [ "$(grep -c '^FAIL' "$m/todos.out")" = "$(grep -c '^FAIL allocs ' "$m/todos.out")" ]; then
		echo "desktop: allocs: the mutant with one more copy per update fails on its allocation limits alone: $(grep -m1 '^FAIL allocs ' "$m/todos.out" | sed 's/^FAIL //' | cut -c1-160)"
	else
		echo "desktop: FAIL allocs: the mutant with one more copy per update was not caught by the limits alone (exit $code)"
		grep FAIL "$m/todos.out" | head -5
		return 1
	fi
}

# Dev mode level 1 on the desktop (docs/gpu/blitz-design.md 12, "Sets and dev mode";
# host/src/dev.rs), headless on the windows example (tests/desktop/dev): the state round
# trip (state-save.txt writes the file, state-load.txt finds both windows at those sizes,
# and fails without the file), SIGTERM during a `wait` (exit 0, the state written through
# the normal shutdown), the error overlay over every window (overlay.txt), then the loop of
# `boink dev` imitated (tests/desktop/dev/run.sh --selftest).
dev_test() {
	local dir=$OUT/dev exe code fails=0 state t
	exe=$(build_app examples/desktop/windows.roc) || { echo "desktop: FAIL dev: the windows example did not build"; return 1; }
	rm -rf "$dir"
	mkdir -p "$dir"
	state=$dir/app/.boink/windows/dev-state
	run_dev() { # name state [env...]: the script tests/desktop/dev/NAME.txt; sets code
		local name=$1 st=$2
		shift 2
		code=0
		env BOINK_DEV_STATE="$st" "$@" timeout 60 "$exe" --boink-check --boink-ui "tests/desktop/dev/$name.txt" > "$dir/$name.out" 2> "$dir/$name.err" || code=$?
	}
	run_dev state-save "$state"
	if [ $code -ne 0 ] || ! grep -qx 'window main_window - - 500 400' "$state" || ! grep -qx 'window prefs - - 350 260' "$state"; then
		echo "desktop: FAIL dev state-save (exit $code)"; grep -A3 FAIL "$dir/state-save.out" | head; cat "$state" 2> /dev/null; fails=$((fails + 1))
	fi
	run_dev state-load "$state"
	if [ $code -ne 0 ]; then echo "desktop: FAIL dev state-load (exit $code)"; grep -A3 FAIL "$dir/state-load.out" | head; fails=$((fails + 1)); fi
	# Without the state the windows have their first sizes: the script must fail.
	run_dev state-load "$dir/none/dev-state"
	if [ $code -eq 0 ]; then echo "desktop: FAIL dev: state-load passes without a state file"; fails=$((fails + 1)); fi
	run_dev overlay "$dir/overlay/dev-state"
	if [ $code -ne 0 ]; then echo "desktop: FAIL dev overlay (exit $code)"; grep -A3 FAIL "$dir/overlay.out" | head; fails=$((fails + 1)); fi
	# SIGTERM once the size step ran: the `wait 60000` stops, exit 0, the state written.
	local st=$dir/term/dev-state pid t0
	mkdir -p "$dir/term"
	t0=$(date +%s)
	BOINK_DEV_STATE="$st" timeout 90 "$exe" --boink-check --boink-ui tests/desktop/dev/sigterm.txt > "$dir/sigterm.out" 2> "$dir/sigterm.err" &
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
		echo "desktop: FAIL dev sigterm (exit $code after $t s)"; tail -5 "$dir/sigterm.out"; tail -5 "$dir/sigterm.err"; fails=$((fails + 1))
	fi
	# The quit file (the fallback for Windows, which has no SIGTERM): dev-state.quit next to
	# the state file ends the app as SIGTERM does, and the host deletes it once the state is
	# written. A stale one at the start is deleted and ignored.
	local qs=$dir/quit/dev-state tq
	mkdir -p "$dir/quit"
	echo stale > "$qs.quit"
	t0=$(date +%s)
	BOINK_DEV_STATE="$qs" timeout 90 "$exe" --boink-check --boink-ui tests/desktop/dev/sigterm.txt > "$dir/quit.out" 2> "$dir/quit.err" &
	pid=$!
	t=0
	while ! grep -q '^> size 520 410' "$dir/quit.out" 2> /dev/null && [ $t -lt 300 ]; do sleep 0.1; t=$((t + 1)); done
	sleep 0.3
	if [ -e "$qs.quit" ]; then echo "desktop: FAIL dev quit: the stale quit file was not removed at the start"; fails=$((fails + 1)); fi
	: > "$qs.quit"
	code=0
	wait "$pid" || code=$?
	tq=$(($(date +%s) - t0))
	if [ $code -ne 0 ] || [ $tq -ge 50 ] || ! grep -q '^> quit file: dev state written' "$dir/quit.out" || ! grep -qx 'window main_window - - 520 410' "$qs" 2> /dev/null || [ -e "$qs.quit" ]; then
		echo "desktop: FAIL dev quit file (exit $code after $tq s)"; tail -5 "$dir/quit.out"; tail -5 "$dir/quit.err"; ls -l "$dir/quit"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] && echo "desktop: dev: state round trip, SIGTERM (exit 0 after ${t} s, state written), the quit file (exit 0 after ${tq} s, state written, file removed), error overlay: pass"
	bash tests/desktop/dev/run.sh --selftest > "$dir/selftest.log" 2>&1 || { echo "desktop: FAIL dev: the boink dev loop (tests/desktop/dev/run.sh --selftest)"; tail -30 "$dir/selftest.log"; fails=$((fails + 1)); }
	[ $fails -eq 0 ] && tail -1 "$dir/selftest.log"
	keep_test || fails=$((fails + 1))
	specs_test || fails=$((fails + 1))
	[ $fails -eq 0 ]
}

# Dev mode level 2 on the desktop (docs/gpu/blitz-design.md 12, D3; host/src/dev.rs, the
# engine's devSwap): new markup with no build, from `dev-specs` next to the state file.
# boink's half is not there yet, so the files come from tests/desktop/dev/specs.zig (boink's
# own markup.zig: split, compare, encode) on `boink emit` of an edited template.
# specs_app DIR: a copy of examples/desktop/todomvc_tpl in DIR (4 levels below the
# repository), built with BOINK_DEV_HOST=1, and three edits made into dev-specs files:
# DIR/specs1 (the h1 text "my todos"), DIR/same (the h1 text "MY todos": the length of
# specs1) and DIR/specs2 (only the header's class "header big"), all for build 1;
# DIR/stale is specs1 for build 9. Prints the binary.
specs_app() { # dir [keep]
	local d=$1 tool=$OUT/dev-specs-tool/specs b exe e
	rm -rf "$d"
	mkdir -p "$d/app" "$d/e1" "$d/e2" "$d/e3" "$OUT/dev-specs-tool"
	cp examples/desktop/todomvc_tpl/TodoMvc.boink "$d/app/"
	sed -e 's#"\.\./\.\./\.\./#"../../../../#g' examples/desktop/todomvc_tpl/app.roc > "$d/app/app.roc"
	if [ "${2:-}" = keep ]; then
		sed 's/^app \[Model, init!, ops, view\]/app [Model, init!, ops, view, keep]/' "$d/app/app.roc" > "$d/app.roc.tmp" && mv "$d/app.roc.tmp" "$d/app/app.roc"
		printf '%s\n' '' 'keep : Ctx.Keep(Model)' \
			'keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }' >> "$d/app/app.roc"
	fi
	sed 's#<h1>todos</h1>#<h1>my todos</h1>#' "$d/app/TodoMvc.boink" > "$d/e1/TodoMvc.boink"
	sed 's#<header class="header">#<header class="header big">#' "$d/app/TodoMvc.boink" > "$d/e2/TodoMvc.boink"
	sed 's#<h1>todos</h1>#<h1>MY todos</h1>#' "$d/app/TodoMvc.boink" > "$d/e3/TodoMvc.boink"
	for e in e1 e2 e3; do cmp -s "$d/app/TodoMvc.boink" "$d/$e/TodoMvc.boink" && { echo "desktop: FAIL dev specs: edit $e was not made (TodoMvc.boink changed)" >&2; return 1; }; done
	local dk=
	[ "${2:-}" = keep ] && dk=1
	exe=$(BOINK_DEV_HOST=1 BOINK_DEV_KEEP=$dk build_app "$d/app/app.roc") || { echo "desktop: FAIL dev specs: the TodoMVC copy did not build on the dev host" >&2; return 1; }
	case $exe in *-dev) ;; *) echo "desktop: FAIL dev specs: $exe is not a dev build" >&2; return 1 ;; esac
	# markup.zig reads the frontend schemas (schema.zig, since E5): each boink.zon is a module.
	tools/zig/zig build-exe -OReleaseSafe --dep markup -Mroot=tests/desktop/dev/specs.zig \
		--dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink -Mmarkup=zig/boink/src/markup.zig \
		-Mcore_boink=packages/core/boink.zon -Mhtml_boink=packages/html/boink.zon -Mdvui_boink=packages/dvui/boink.zon -Mmacos_boink=packages/macos/boink.zon \
		-femit-bin="$tool" --cache-dir "$OUT/zig-cache" --global-cache-dir "$OUT/zig-global-cache" >&2 || return 1
	b=$(boink_bin) || return 1
	for e in e1 e2 e3; do "$b" emit "$d/$e/TodoMvc.boink" > "$d/$e/TodoMvc.roc" || return 1; done
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e1/TodoMvc.roc" 1 1 "$d/specs1" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e2/TodoMvc.roc" 1 2 "$d/specs2" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e1/TodoMvc.roc" 9 3 "$d/stale" >&2 || return 1
	"$tool" "$d/app/.boink/app/TodoMvc.roc" "$d/e3/TodoMvc.roc" 1 4 "$d/same" >&2 || return 1
	[ "$(stat -c %s "$d/same")" = "$(stat -c %s "$d/specs1")" ] || { echo "desktop: FAIL dev specs: same and specs1 differ in length" >&2; return 1; }
	echo "$exe"
}

# Headless (tests/desktop/dev/specs.txt): two swaps in a row, the second not built on the
# first, the todos typed before kept and their handlers working; a file for another build
# changes nothing; the exit checks (no live Roc allocation, no engine heap) hold. Between
# them, `same` is written over specs1 in place with its mtime put back: the same stamp
# (mtime, inode, length), so only its seq tells the host that it changed (D3c).
specs_test() {
	local d=$OUT/dev-specs exe pid code=0 m t st
	exe=$(specs_app "$d") || return 1
	st=$d/app/.boink/app/dev-state
	mkdir -p "$(dirname "$st")"
	BOINK_DEV_STATE="$st" BOINK_DEV_BUILD=1 timeout 120 "$exe" --boink-check --boink-ui tests/desktop/dev/specs.txt > "$d/out" 2> "$d/err" &
	pid=$!
	for m in specs1 same specs2 stale; do
		t=0
		while ! grep -q "^> mark $m" "$d/out" 2> /dev/null && kill -0 "$pid" 2> /dev/null && [ $t -lt 600 ]; do sleep 0.1; t=$((t + 1)); done
		if [ $m = same ]; then
			python3 -I - "$(dirname "$st")/dev-specs" "$d/same" <<-'PY' || { echo "desktop: FAIL dev specs: the same-stamp write"; kill "$pid" 2> /dev/null; }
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
		echo "desktop: FAIL dev specs (exit $code)"; grep -B2 -A3 FAIL "$d/out" | head -20; grep '\[host\] dev:' "$d/err"; return 1
	fi
	echo "desktop: dev specs: three markup swaps with no build (h1 text; h1 text again with the same file stamp, seen by its seq; the header class against the build's spec), 3 todos kept with their handlers, another build's file ignored, $(grep -o 'markup 1 swapped ([0-9]* ops) in [0-9]* us' "$d/err")"
}

# In a real window (dev --window): the window loop takes both swaps and the stale file, an
# idle dev window asks for no frame while it polls dev-specs, and SIGTERM after the swaps
# writes the window's place and the model (`ops_keep_dev`). Prints the save-to-paint time
# of each swap (the host's `painted` line: from the mtime of dev-specs to the frame).
specs_window() {
	local d=$OUT/dev-specs-window exe st pid code t fails=0
	exe=$(specs_app "$d" keep) || return 1
	st=$d/dev-state
	code=0
	BOINK_DEV_STATE="$st" BOINK_DEV_BUILD=1 timeout 60 "$exe" 2 --boink-check --boink-exit-after 1500 > "$d/idle.log" 2>&1 || code=$?
	if [ $code -ne 0 ] || ! grep -qE 'idle 1500 ms after the first frame: .*, 0 by the host' "$d/idle.log"; then
		echo "desktop: FAIL dev specs window: an idle dev window (exit $code)"; grep '\[host\] window\|dev:' "$d/idle.log"; fails=$((fails + 1))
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
		echo "desktop: FAIL dev specs window (exit $code)"; grep '\[host\] dev:\|check:\|live\|FAIL' "$d/run.log"; cat "$st" 2> /dev/null; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] && echo "desktop: dev specs window: no host frame while idle and polling, two swaps and a stale file in the window loop (save to paint: $(grep -o 'markup [0-9]* painted [0-9.]* ms' "$d/run.log" | sed 's/ painted / /' | paste -sd, - | sed 's/,/, /g')), then SIGTERM wrote 430x520 and the model"
	[ $fails -eq 0 ]
}

# Dev mode level 3 on the desktop (docs/DEV-MODEL-KEEP.md, D4a and D4c; docs/gpu/
# blitz-design.md 12, "Dev mode level 3"), headless (tests/desktop/dev/keep-*.txt):
# - todos (examples/desktop/todos.roc, the `keep` flavor): keep-save.txt writes the model
#   (dev-state.model, `model N` in the state file), keep-load.txt finds it after `init!`
#   (and fails without the file); a copy whose Model renames `draft` to `entry` starts
#   fresh with the reason on stderr and the notice over the window (keep-fresh.txt);
# - an app without `keep` (the windows example, plain flavor): a model file left there is
#   "not kept: no keep", its save writes no model file and no `model` record;
# - init!'s tasks (tests/desktop/dev/keep_init.roc): their writes reach the kept model;
# - TodoMVC (a copy of examples/desktop/todomvc_tpl with `keep`, built by boink on the
#   `ops_keep` flavor): its model through roc_keep_save and roc_keep_load;
# - D4c-1 (tests/desktop/dev/keep_crash.roc): a `keep.save` that crashes still writes the
#   state file and exits 0; a `keep.load` that crashes or overflows its stack starts fresh;
# then the loop of `boink dev` imitated on todos (tests/desktop/dev/run.sh --selftest-keep),
# with SIGTERM and with the quit file, and the template TodoMVC through `boink dev
# --host=desktop` (--selftest-keep-tpl, D4e). Builds use BOINK_DEV_KEEP=1, as a plain
# build does not choose keep (S7). Every run is under --boink-check: the render law, the
# exit check of live Roc allocations and the engine's heap.
keep_test() {
	local dir=$OUT/dev-keep exe code fails=0 st n
	rm -rf "$dir"
	mkdir -p "$dir"
	run_keep() { # exe script state: tests/desktop/dev/SCRIPT.txt; sets code
		code=0
		BOINK_DEV_STATE="$3" timeout 60 "$1" --boink-check --boink-ui "tests/desktop/dev/$2.txt" > "$dir/$2.out" 2> "$dir/$2.err" || code=$?
	}
	keep_fail() { # message: the last run's FAIL lines follow
		echo "desktop: FAIL dev keep: $1"
		grep -h -A3 FAIL "$dir/$2.out" 2> /dev/null | head -8
		grep -h '\[host\] dev:\|live\|exit check' "$dir/$2.err" 2> /dev/null | head -8
		fails=$((fails + 1))
	}
	# 1. todos: save, then load.
	# A plain build does not choose keep (S7): only BOINK_DEV_KEEP=1 (boink dev stages its own).
	[ -z "$(BOINK_DEV_KEEP='' flavor_of examples/desktop/todos.roc)" ] || { echo "desktop: FAIL dev keep: a plain build of todos chooses $(BOINK_DEV_KEEP='' flavor_of examples/desktop/todos.roc)"; return 1; }
	[ "$(BOINK_DEV_KEEP=1 flavor_of examples/desktop/todos.roc)" = keep ] || { echo "desktop: FAIL dev keep: BOINK_DEV_KEEP=1 does not choose keep for todos"; return 1; }
	local BOINK_DEV_KEEP=1
	export BOINK_DEV_KEEP
	exe=$(build_app examples/desktop/todos.roc) || { echo "desktop: FAIL dev keep: todos did not build"; return 1; }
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
	sed -e 's#"\.\./\.\./#"../../../../../#g' -e 's/draft/entry/g' examples/desktop/todos.roc > "$r/app/todos_entry.roc"
	cp examples/desktop/tw.css "$r/app/"
	grep -q 'entry : Str' "$r/app/todos_entry.roc" || { echo "desktop: FAIL dev keep: the rename was not made (examples/desktop/todos.roc changed)"; return 1; }
	exe=$(build_app "$r/app/todos_entry.roc") || { echo "desktop: FAIL dev keep: the renamed todos did not build"; return 1; }
	mkdir -p "$r/state"
	cp "$st" "$st.model" "$r/state/"
	run_keep "$exe" keep-fresh "$r/state/dev-state"
	if [ $code -ne 0 ] || ! grep -q '^\[host\] dev: model not kept: .*entry' "$dir/keep-fresh.err" || ! grep -q 'dev: notice shown' "$dir/keep-fresh.err" || ! grep -q 'dev: notice removed' "$dir/keep-fresh.err"; then
		keep_fail "keep-fresh after the field rename (exit $code)" keep-fresh
	fi
	local why
	why=$(grep -m1 'model not kept' "$dir/keep-fresh.err" | sed 's/^\[host\] dev: //')
	# 3. An app without `keep` (the windows example, plain flavor) and a model file there.
	# BOINK_DEV_KEEP=1 changes nothing for it.
	exe=$(build_app examples/desktop/windows.roc) || { echo "desktop: FAIL dev keep: the windows example did not build"; return 1; }
	mkdir -p "$dir/nokeep"
	cp "$st" "$st.model" "$dir/nokeep/"
	code=0
	BOINK_DEV_STATE="$dir/nokeep/dev-state" timeout 60 "$exe" --boink-check --boink-ui tests/desktop/dev/state-save.txt > "$dir/nokeep.out" 2> "$dir/nokeep.err" || code=$?
	if [ $code -ne 0 ] || ! grep -q '^\[host\] dev: model not kept: no keep$' "$dir/nokeep.err" || ! grep -q '^\[host\] dev: model not saved: no keep$' "$dir/nokeep.err" \
		|| [ -e "$dir/nokeep/dev-state.model" ] || grep -q '^model ' "$dir/nokeep/dev-state"; then
		echo "desktop: FAIL dev keep: the app without keep (exit $code)"; grep '\[host\] dev:' "$dir/nokeep.err"; ls "$dir/nokeep"; fails=$((fails + 1))
	fi
	# 4. init!'s tasks write to the kept model.
	exe=$(build_app tests/desktop/dev/keep_init.roc) || { echo "desktop: FAIL dev keep: keep_init did not build"; return 1; }
	run_keep "$exe" keep-init-save "$dir/init/dev-state"
	[ $code -eq 0 ] && [ -s "$dir/init/dev-state.model" ] || keep_fail "keep-init-save (exit $code)" keep-init-save
	run_keep "$exe" keep-init-load "$dir/init/dev-state"
	[ $code -eq 0 ] && grep -q 'dev: model kept' "$dir/keep-init-load.err" || keep_fail "keep-init-load (exit $code)" keep-init-load
	# 5. TodoMVC from its template on the ops_keep flavor: a copy one directory deeper.
	local t=$dir/todomvc_keep
	mkdir -p "$t"
	cp examples/desktop/todomvc_tpl/TodoMvc.boink "$t/"
	sed -e 's#"\.\./\.\./\.\./#"../../../../#g' -e 's/^app \[Model, init!, ops, view\]/app [Model, init!, ops, view, keep]/' examples/desktop/todomvc_tpl/app.roc > "$t/app.roc"
	printf '%s\n' '' '# Dev mode level 3 (scripts/desktop.sh dev): the derived JSON codec.' \
		'keep : Ctx.Keep(Model)' \
		'keep = { save: |m| Json.to_str_try(m).map_err(Str.inspect), load: |text, _fresh| Json.parse(text).map_err(Str.inspect) }' >> "$t/app.roc"
	grep -q '^app \[Model, init!, ops, view, keep\]' "$t/app.roc" || { echo "desktop: FAIL dev keep: the TodoMVC copy has no keep (examples/desktop/todomvc_tpl/app.roc changed)"; return 1; }
	[ "$(flavor_of "$t/app.roc")" = ops_keep ] || { echo "desktop: FAIL dev keep: the TodoMVC copy does not get the ops_keep flavor"; return 1; }
	exe=$(build_app "$t/app.roc") || { echo "desktop: FAIL dev keep: the TodoMVC copy did not build"; return 1; }
	run_keep "$exe" keep-todomvc-save "$dir/todomvc/dev-state"
	[ $code -eq 0 ] && grep -q '"filter":"active"' "$dir/todomvc/dev-state.model" 2> /dev/null || keep_fail "keep-todomvc-save (exit $code)" keep-todomvc-save
	run_keep "$exe" keep-todomvc-load "$dir/todomvc/dev-state"
	[ $code -eq 0 ] && grep -q 'dev: model kept' "$dir/keep-todomvc-load.err" || keep_fail "keep-todomvc-load (exit $code)" keep-todomvc-load
	# 6. D4c-1: a crash in keep.save or keep.load (tests/desktop/dev/keep_crash.roc) runs on a
	# fiber and does not end the app: the save's state file is still written (no model) and
	# the app exits 0; a load that crashes (or overflows its stack) gives a fresh start.
	exe=$(build_app tests/desktop/dev/keep_crash.roc) || { echo "desktop: FAIL dev keep: keep_crash did not build"; return 1; }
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
	[ $fails -eq 0 ] && echo "desktop: dev keep: todos kept ($n bytes) and fresh after a field rename ($why), an app without keep, init!'s task on the kept model, TodoMVC on ops_keep, a crashing save and load (crash, stack overflow): pass"
	local lp
	for lp in sigterm quit-file; do
		if [ $lp = sigterm ]; then
			bash tests/desktop/dev/run.sh --selftest-keep > "$dir/selftest-$lp.log" 2>&1
		else
			bash tests/desktop/dev/run.sh --selftest-keep --quit-file > "$dir/selftest-$lp.log" 2>&1
		fi || { echo "desktop: FAIL dev keep: the boink dev loop ($lp; tests/desktop/dev/run.sh --selftest-keep)"; tail -40 "$dir/selftest-$lp.log"; fails=$((fails + 1)); continue; }
		tail -1 "$dir/selftest-$lp.log"
	done
	# D4e: the template TodoMVC, which has no keep, through `boink dev --host=desktop` (boink
	# stages keep): kept over a build of a handler's code, a markup handler swapped.
	if bash tests/desktop/dev/run.sh --selftest-keep-tpl > "$dir/selftest-tpl.log" 2>&1; then
		tail -1 "$dir/selftest-tpl.log"
	else
		echo "desktop: FAIL dev keep: the template TodoMVC through boink dev (tests/desktop/dev/run.sh --selftest-keep-tpl)"; tail -40 "$dir/selftest-tpl.log"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ]
}

# Dev mode level 3 in a real window (CI step desktop-dev-window, after the loop of
# run.sh --selftest --window). Nothing is injected, so the model changes by the app's
# arguments: todos (the `keep` flavor) starts with 3 todos from them; SIGTERM after the first
# frame saves the model and the window's place through the window loop's turn. The next run,
# with no arguments, opens as "Todos (3)" (the kept model; fresh it would be "Todos (0)") at
# the saved size. A copy whose Model renames `draft` to `entry` opens as "Todos (0)", says
# `model not kept` and shows the notice for its 4 s, then removes it (the window loop's
# wakeup), and closes itself.
keep_window() {
	local dir=$OUT/dev-keep-window exe exe2 st code pid t fails=0
	rm -rf "$dir"
	mkdir -p "$dir/app"
	local BOINK_DEV_KEEP=1
	export BOINK_DEV_KEEP
	exe=$(build_app examples/desktop/todos.roc) || { echo "desktop: FAIL dev keep window: todos did not build"; return 1; }
	sed -e 's#"\.\./\.\./#"../../../../#g' -e 's/draft/entry/g' examples/desktop/todos.roc > "$dir/app/todos_entry.roc"
	cp examples/desktop/tw.css "$dir/app/"
	exe2=$(build_app "$dir/app/todos_entry.roc") || { echo "desktop: FAIL dev keep window: the renamed todos did not build"; return 1; }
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
		echo "desktop: FAIL dev keep window: the save on SIGTERM (exit $code)"; grep '\[host\] dev:\|FAIL\|live' "$dir/1.log"; cat "$st" 2> /dev/null; fails=$((fails + 1))
	fi
	code=0
	BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-exit-after 1500 > "$dir/2.log" 2>&1 || code=$?
	if [ $code -ne 0 ] || ! grep -q '\[host\] dev: model kept' "$dir/2.log" || ! grep -q 'window 0: opened "Todos (3)"' "$dir/2.log" || ! grep -q 'dev: window main restored at 420x500' "$dir/2.log"; then
		echo "desktop: FAIL dev keep window: the kept model (exit $code)"; grep '\[host\] dev:\|window 0\|FAIL\|live' "$dir/2.log"; fails=$((fails + 1))
	fi
	code=0
	BOINK_DEV_STATE="$st" timeout 60 "$exe2" --boink-check --boink-exit-after 6000 > "$dir/3.log" 2>&1 || code=$?
	if [ $code -ne 0 ] || ! grep -q '\[host\] dev: model not kept: .*entry' "$dir/3.log" || ! grep -q 'window 0: opened "Todos (0)"' "$dir/3.log" \
		|| ! grep -q 'dev: notice shown' "$dir/3.log" || ! grep -q 'dev: notice removed' "$dir/3.log"; then
		echo "desktop: FAIL dev keep window: the field rename (exit $code)"; grep '\[host\] dev:\|window 0\|FAIL\|live' "$dir/3.log"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] && echo "desktop: dev keep window: saved on SIGTERM in the window loop, kept in the next window (\"Todos (3)\", 420x500), not kept after a field rename (notice shown, removed after 4 s)"
	[ $fails -eq 0 ]
}

run_app() { # src args...
	local exe
	exe=$(build_app "$1") || return 1
	shift
	"$exe" "$@"
}

# Milestone M6: three OS windows from one view (examples/desktop/windows.roc with its
# `prefs` and `bare` arguments): each opens with its title and size, the app idles, and
# closes itself (nothing injected).
windows_check() {
	local exe log=$OUT/windows.log code=0
	exe=$(build_app examples/desktop/windows.roc) || return 1
	timeout 60 "$exe" prefs bare --boink-check --boink-exit-after 1500 > "$log" 2>&1 || code=$?
	cat "$log"
	[ $code -eq 0 ] || { echo "desktop: FAIL windows (exit $code)"; return 1; }
	local want
	for want in 'window 0: "Windows (prefs open)" 420x320' 'window 1: "Preferences" 300x200' 'window 2: "Bare" 240x120'; do
		grep -qF "$want" "$log" || { echo "desktop: FAIL windows: no line with $want"; return 1; }
	done
	# One GPU device and one vello renderer for the three windows (anyrender patch 0001,
	# counted by 0002); with BOINK_SHARED_GPU=0 one of each per window.
	grep -qF 'gpu: 1 devices, 1 vello renderers for 3 windows (shared)' "$log" || { echo "desktop: FAIL windows: the three windows do not share one device: $(grep -o 'gpu: .*' "$log" || echo 'no gpu line')"; return 1; }
	local log0=$OUT/windows-unshared.log
	code=0
	BOINK_SHARED_GPU=0 timeout 60 "$exe" prefs bare --boink-check --boink-exit-after 1500 > "$log0" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log0"; echo "desktop: FAIL windows with BOINK_SHARED_GPU=0 (exit $code)"; return 1; }
	grep -qF 'gpu: 3 devices, 3 vello renderers for 3 windows (BOINK_SHARED_GPU=0)' "$log0" || { echo "desktop: FAIL windows: BOINK_SHARED_GPU=0 did not make one device per window: $(grep -o 'gpu: .*' "$log0" || echo 'no gpu line')"; return 1; }
	echo "desktop: windows ok (three OS windows with their titles and sizes; $(grep -o 'gpu: [0-9]* devices' "$log") for three windows, $(grep -o '[0-9]* devices' "$log0") with BOINK_SHARED_GPU=0)"
}

# Milestone M6: the AT-SPI check (tests/desktop/a11y/run.sh) on four apps. On macOS (M7)
# the Accessibility check of tests/desktop/macos/ax-check.sh on counter and windows.
a11y() {
	local dir=$OUT/a11y-bin a
	mkdir -p "$dir"
	if [ "$OS" = Darwin ]; then
		for a in counter windows; do
			"$ROC" build --output="$dir/$a" "examples/desktop/$a.roc" > "$OUT/a11y-build-$a.log" 2>&1 || { cat "$OUT/a11y-build-$a.log"; echo "desktop: FAIL a11y: $a did not build"; return 1; }
		done
		sh tests/desktop/macos/ax-check.sh "$dir"
		return
	fi
	for a in examples/desktop/counter.roc:counter examples/desktop/todos.roc:todos examples/widgets/desktop.roc:widgets examples/desktop/windows.roc:windows; do
		rm -f "$dir/${a#*:}"
		"$ROC" build --output="$dir/${a#*:}" "${a%:*}" > "$OUT/a11y-build-${a#*:}.log" 2>&1 || { cat "$OUT/a11y-build-${a#*:}.log"; echo "desktop: FAIL a11y: ${a%:*} did not build"; return 1; }
	done
	sh tests/desktop/a11y/run.sh "$dir"
}

# The window smoke check: open, first frame, 3 s idle, close (self-closing, no input).
# Frames the host may ask for in the idle 3 s (Q16: it asks for none).
IDLE_HOST=0
window_check() {
	local src=${1:-examples/desktop/todos.roc} exe log=$OUT/window.log code=0
	exe=$(build_app "$src") || return 1
	mkdir -p "$ROOT/.tmp/screens/blitz-m2"
	timeout 60 "$exe" --boink-check --boink-exit-after 3000 --boink-screenshot "$ROOT/.tmp/screens/blitz-m2/$(basename "$src" .roc)-window.png" > "$log" 2>&1 || code=$?
	cat "$log"
	[ $code -eq 0 ] || { echo "desktop: FAIL window $src (exit $code)"; return 1; }
	# Idle: at most 150 ms of CPU and IDLE_HOST frames by the host in the 3 s after the
	# first frame. Q16: a frame after an event (the user's pointer over the window on a
	# shared desktop, a focus change) or that only the system asked for (winit's
	# decorations) is not the host's; the host counts its own ("N by the host").
	local cpu frames host
	cpu=$(sed -n 's/.*idle 3000 ms after the first frame: \([0-9]*\) ms CPU, .*/\1/p' "$log")
	frames=$(sed -n 's/.*idle 3000 ms after the first frame: [0-9]* ms CPU, \([0-9]*\) frames.*/\1/p' "$log")
	host=$(sed -n 's/.*idle 3000 ms after the first frame: .* total), \([0-9]*\) by the host,.*/\1/p' "$log")
	if [ -z "$cpu" ] || [ -z "$host" ] || [ "$cpu" -gt 150 ] || [ "$host" -gt "$IDLE_HOST" ]; then
		echo "desktop: FAIL window $src: not idle (CPU ${cpu:-?} ms, ${frames:-?} frames in 3 s, ${host:-?} by the host; want at most $IDLE_HOST)"
		return 1
	fi
	echo "desktop: window $src ok (idle: $cpu ms CPU, $frames frames in 3 s, $host by the host)"
}

# Desktop work queue Q8 (docs/ANIMATION_DESIGN.md, A0): in a real window, frames run while
# a CSS animation runs and stop when it ends. tests/parity/anim/anim_desktop.roc starts a 1 s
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
	exe=$(build_app tests/parity/anim/anim_desktop.roc) || return 1
	timeout 60 "$exe" --boink-check --boink-exit-after 3000 > "$log" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log"; echo "desktop: FAIL anim window (exit $code)"; return 1; }
	line=$(grep 'idle 3000 ms after the first frame: ' "$log")
	frames=$(echo "$line" | sed -n 's/.*idle 3000 ms after the first frame: [0-9]* ms CPU, \([0-9]*\) frames.*/\1/p')
	last=$(echo "$line" | sed -n 's/.*, the last \([0-9]*\) ms after the first.*/\1/p')
	ended=$(echo "$line" | sed -n 's/.*, the animations ended \([0-9]*\) ms after the first.*/\1/p')
	after=$(echo "$line" | sed -n 's/.*frames after their end (\([0-9]*\) by the host).*/\1/p')
	if [ -z "$frames" ] || [ "$frames" -lt 10 ] || [ -z "$ended" ] || [ -z "$after" ] || [ "$after" -gt "$ANIM_AFTER" ]; then
		cat "$log"
		echo "desktop: FAIL anim window: ${frames:-?} frames, the animations $( [ -n "$ended" ] && echo "ended $ended ms after the first frame, ${after:-?} frames after their end" || echo "never ended" ) (want at least 10 frames, an end, at most $ANIM_AFTER frames by the host after it)"
		return 1
	fi
	echo "desktop: anim window ok ($frames frames while the 1 s animation ran; it ended $ended ms after the first frame, $after frame(s) after its end, the last frame at $last ms; idle after)"
}

# Step A9 (docs/ANIMATION_DESIGN.md 8.7.5): in a real window, a mounted `frame`
# subscription draws frames, and the loop goes idle after its UNSUB.
# tests/desktop/queue/frame.roc steps a 1 s tween from its first frame; the subscription goes
# when the value settled. In the 3 s after the first frame, frames must have run (at least
# 10), the frame subscription must have ended (the host reports it as the animations' end),
# and at most ANIM_AFTER frames by the host may follow its end. Nothing is injected.
frame_window_check() {
	local exe log=$OUT/frame-window.log code=0 frames ended after line
	exe=$(build_app tests/desktop/queue/frame.roc) || return 1
	timeout 60 "$exe" --boink-check --boink-exit-after 3000 > "$log" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log"; echo "desktop: FAIL frame window (exit $code)"; return 1; }
	line=$(grep 'idle 3000 ms after the first frame: ' "$log")
	frames=$(echo "$line" | sed -n 's/.*idle 3000 ms after the first frame: [0-9]* ms CPU, \([0-9]*\) frames.*/\1/p')
	ended=$(echo "$line" | sed -n 's/.*, the animations ended \([0-9]*\) ms after the first.*/\1/p')
	after=$(echo "$line" | sed -n 's/.*frames after their end (\([0-9]*\) by the host).*/\1/p')
	if [ -z "$frames" ] || [ "$frames" -lt 10 ] || [ -z "$ended" ] || [ -z "$after" ] || [ "$after" -gt "$ANIM_AFTER" ]; then
		cat "$log"
		echo "desktop: FAIL frame window: ${frames:-?} frames, the frame subscription $( [ -n "$ended" ] && echo "ended $ended ms after the first frame, ${after:-?} frames by the host after its end" || echo "never ended" ) (want at least 10 frames, an end, at most $ANIM_AFTER frames by the host after it)"
		return 1
	fi
	echo "desktop: frame window ok ($frames frames while the 1 s tween ran; its frame subscription ended $ended ms after the first frame, $after frame(s) by the host after its end; idle after)"
}

# Step A4 leftover, done in A5 (docs/ANIMATION_DESIGN.md 8.4): in a real window the loop
# wakes at the 10 s guard of a leave with no other input. tests/desktop/queue/guard.roc
# hides a part 300 ms after the start; its outro is a paused animation (no frames, no end),
# so only the guard ends the leave, near 10 s after the first frame. Without the wake the
# leave would end only at the exit (14 s). The window draws no frames while the leave
# waits: at most GUARD_FRAMES frames by the host in the 14 s (the hide and the REMOVE
# redraw once each). Nothing is injected.
GUARD_FRAMES=2
guard_window_check() {
	local exe log=$OUT/guard-window.log code=0 at line host
	exe=$(build_app tests/desktop/queue/guard.roc) || return 1
	timeout 60 "$exe" --boink-check --boink-exit-after 14000 > "$log" 2>&1 || code=$?
	[ $code -eq 0 ] || { cat "$log"; echo "desktop: FAIL guard window (exit $code)"; return 1; }
	at=$(sed -n 's/.*window: 1 outro(s) ended \([0-9]*\) ms after the first frame.*/\1/p' "$log" | head -1)
	line=$(grep 'idle 14000 ms after the first frame: ' "$log")
	host=$(echo "$line" | sed -n 's/.* total), \([0-9]*\) by the host,.*/\1/p')
	if [ -z "$at" ] || [ "$at" -lt 9000 ] || [ "$at" -gt 12000 ] || [ -z "$host" ] || [ "$host" -gt "$GUARD_FRAMES" ]; then
		cat "$log"
		echo "desktop: FAIL guard window: the outro ended ${at:-never} ms after the first frame (want 9000 to 12000), ${host:-?} frames by the host (want at most $GUARD_FRAMES)"
		return 1
	fi
	echo "desktop: guard window ok (the loop woke at the guard: the outro ended $at ms after the first frame; $host frame(s) by the host in 14 s)"
}

# Desktop work queue Q6a: the system colour scheme from a fake XDG desktop portal in a
# private D-Bus session (tests/desktop/theme/run.sh): the todos window is dark, light or
# follows a change as the portal says; Q6b M2: examples/desktop/scheme.roc, the values Roc
# gets from Html.on_scheme and Html.on_reduced_motion. A skip (77: no AT-SPI launcher for the private
# session, no python3-gi) is reported, not failed.
theme_check() {
	local exe scheme code=0
	exe=$(build_app examples/desktop/todos.roc) || return 1
	scheme=$(build_app examples/desktop/scheme.roc) || return 1
	sh tests/desktop/theme/run.sh "$exe" "$scheme" || code=$?
	case $code in
	0) echo "desktop: theme ok (the portal's color-scheme: dark, light, no preference, version 1, SettingChanged, no portal; reduced-motion: 4 cases; Roc's media subscriptions: 3 cases)" ;;
	77) echo "desktop: theme skipped (no private session or python3-gi)" ;;
	*) echo "desktop: FAIL theme (exit $code)"; return 1 ;;
	esac
}

bless() {
	host
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		timeout 60 "$exe" --boink-check --boink-script "$2" > "$3" || echo "desktop: $1 exited $? (check $3)"
		echo "desktop: wrote $3"
	done
	BLESS=1 ui
}

case ${1:-} in
glue) shift; glue "$@" ;;
blitz) blitz ;;
host) host ;;
test) test_all ;;
unit) unit_tests; [ "$UNIT_FAILS" -eq 0 ] ;;
crt) shift; crt "$@" ;;
bless) bless ;;
sched) shift; host > /dev/null; sched "$@" ;;
bless-sched) shift; host > /dev/null; bless_sched "$@" ;;
fiberpf) fiberpf ;;
scripted) scripted ;;
real) shift; host > /dev/null; real ;;
net) net ;;
ui) shift; host > /dev/null; ui "$@" ;;
perf) host > /dev/null; tests/desktop/perf/run.sh; ROC="$ROC" tests/desktop/perf/biglist.sh ;;
run) shift; host > /dev/null; run_app "$@" ;;
build) shift; host > /dev/null; build_app "$@" ;;
dev-host) dev_host ;;
spec-host) spec_host ;;
dev-specs) shift; host > /dev/null; if [ "${1:-}" = --window ]; then specs_window; else specs_test; fi ;;
sets) host > /dev/null; sets ;;
scopes) host > /dev/null; scopes ;;
edits) host > /dev/null; edits ;;
allocs) host > /dev/null; allocs ;;
ops) ops_flavor && echo "$ROOT/$PF/ops.roc" ;;
flavors) flavors ;;
dev) shift; host > /dev/null; if [ "${1:-}" = --window ]; then bash tests/desktop/dev/run.sh --selftest --window && keep_window && specs_window; else dev_test; fi ;;
window) shift; host > /dev/null; window_check "$@" && { [ $# -gt 0 ] || { theme_check && anim_window_check && frame_window_check && guard_window_check; }; } ;;
windows) host > /dev/null; windows_check ;;
a11y) host > /dev/null; a11y ;;
cross) shift; cross "$@" ;;
windows-bundle) windows_bundle ;;
*) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
