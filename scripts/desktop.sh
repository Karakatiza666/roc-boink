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
#                                       database when it has the rev, else from GitHub
#   scripts/desktop.sh host             blitz, then cargo build of the host (build.rs builds the Zig engine),
#                                       then platforms/desktop/targets/x64glibc/: libhost.a and
#                                       the glibc start files and link script for `roc build`
#   scripts/desktop.sh test             host, the engine's Zig unit tests, the Rust unit tests of
#                                       the host and the scheduler (shp-sched), `roc build` of the
#                                       M0 apps and their headless scripts against the expected
#                                       output, the compiler-rt check, the M1 suites: sched,
#                                       fiberpf and scripted, then the Blitz scripts (ui), then
#                                       the real IO suites (net, real)
#   scripts/desktop.sh ui [NAME...]     the headless harness scripts (tests/desktop/m2, m3, m4): the
#                                       apps on a real Blitz document with synthetic input, no
#                                       window (`--shp-ui`, the bundled font), against
#                                       NAME.expected and their rect and pixel goldens
#                                       (tests/desktop/m3/goldens); NAME is m3/textsync or
#                                       textsync; a failing pixel golden leaves the actual image
#                                       in .tmp/desktop/ui/actual/
#   scripts/desktop.sh run APP.roc [ARGS...]   build APP and run it in a window
#   scripts/desktop.sh window [APP.roc] the window smoke check on this display: APP (default
#                                       examples/desktop/todos.roc) opens, paints, stays idle for
#                                       3 s (CPU and frames reported) and closes itself; a
#                                       screenshot of the window's document. Not part of `test`
#                                       (it needs a display: CI step desktop-window); nothing is
#                                       injected
#   scripts/desktop.sh windows          the multi-window check on this display (M6): the windows
#                                       test app with three OS windows (main, preferences,
#                                       bare) opens, paints, idles 1.5 s and closes itself;
#                                       every window's title and size reported and checked
#   scripts/desktop.sh a11y             the AT-SPI check (M6, tests/desktop/a11y): counter,
#                                       todos, widgets and windows in real windows on this
#                                       display, read and acted on over AT-SPI in a private
#                                       D-Bus session (the user's session and settings are
#                                       never touched); skipped (exit 77) without a display,
#                                       dbus-run-session or python3-gi Atspi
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
#                                       fsprobe, wsprobe) with --shp-run and the task scripts of
#                                       the sched apps with `real` against the local servers of
#                                       tests/dvui/net/servers.py (HTTP, HTTPS, ws, wss)
#   scripts/desktop.sh net              the wire tests of the HTTP and WebSocket clients (cargo
#                                       test of hostio::net_tests, tests/desktop/net/run.sh)
#                                       against the same local servers
#   scripts/desktop.sh crt APP.roc...   the compiler-rt check (after test or bless built the
#                                       apps): no symbol strong in two of the Roc app and
#                                       builtins, the Zig engine and Rust
#   scripts/desktop.sh bless            run the M0 and Blitz scripts and write the expected outputs
#                                       and the rect and pixel goldens (SHP_BLESS=1)
#   scripts/desktop.sh bless-sched NAME...   write tests/desktop/sched/NAME.expected (seed 0)
#
# Environment: ROC (default tools/roc/roc), CARGO (default cargo on PATH, else
# ~/.cargo/bin/cargo), CARGO_TARGET_DIR (default .tmp/desktop/target), TMPDIR (.tmp/tmp).
# Heavy steps are meant to run inside a memory-capped scope (scripts/ci.sh step
# desktop-test does that):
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
TARGET=$PF/targets/x64glibc
OUT=$ROOT/.tmp/desktop
# The M0 apps and their scripts: app source, script, expected output.
APPS=(
	"examples/desktop/counter.roc tests/desktop/m0/counter.txt tests/desktop/m0/counter.expected"
	"tests/desktop/m0/lists.roc tests/desktop/m0/lists.txt tests/desktop/m0/lists.expected"
)

# The Blitz scripts (the headless harness, `--shp-ui`): DIR/NAME and the app source; the
# script is tests/desktop/DIR/NAME.txt, its output DIR/NAME.expected, its rect and pixel
# goldens in tests/desktop/DIR/goldens/. M2: the first five; M3: the harness suites; M4:
# the clipboard of text fields, remote images refused and images from data.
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
	"m4/clipboard tests/desktop/m3/forms.roc"
	"m4/images tests/desktop/m4/images.roc"
	"m5/biglist examples/biglist/desktop.roc"
	"m5/biglist-focus examples/biglist/desktop.roc"
	"m5/biglist-look examples/biglist/desktop.roc"
	"m5/ui-select examples/widgets/desktop.roc"
	"m5/ui-menu examples/widgets/desktop.roc"
	"m5/ui-dialog examples/widgets/desktop.roc"
	"m5/ui-slider examples/widgets/desktop.roc"
	"m5/ui-tree examples/widgets/desktop.roc"
	"m5/ui-table examples/widgets/desktop.roc"
	"m5/ui-look examples/widgets/desktop.roc"
	"m6/windows examples/desktop/windows.roc"
)

# The M1 task scripts: NAME (script tests/desktop/sched/NAME.txt, golden NAME.expected,
# the DVUI suite's golden tests/dvui/sched/NAME.expected) or NAME:APP when the app is
# tests/desktop/sched/apps/APP.roc of another name.
SCHED=(rules search lists signup scopes crash:scopes mirrors dashboard uploads checks chat ticker notes)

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
	local rev want db
	rev=$(sed -n 's/^blitz-dom = { git = "[^"]*", rev = "\([0-9a-f]*\)".*/\1/p' "$PF/host/Cargo.toml")
	[ -n "$rev" ] || { echo "desktop: no Blitz rev in $PF/host/Cargo.toml"; return 1; }
	want="$rev $(cd "$BLITZ_PATCHES" && cat series $(cat series) | sha256sum | cut -c1-16)"
	if [ -f "$BLITZ_SRC/.shp-stamp" ] && [ "$(cat "$BLITZ_SRC/.shp-stamp")" = "$want" ]; then return 0; fi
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
		git -C "$BLITZ_SRC" -c user.name=shp -c user.email=shp@localhost commit -q -m "$p"
	done
	echo "$want" > "$BLITZ_SRC/.shp-stamp"
	echo "desktop: Blitz $rev with $(wc -l < "$BLITZ_PATCHES/series") patches in $BLITZ_SRC"
}

# The C runtime an app links with (milestone M6, hermetic): Zig's start file and glibc
# $GLIBC stub libraries (the symbols and versions of that glibc, no code; the executable
# uses the system's glibc at run time, any x86_64 glibc >= $GLIBC) and LLVM's libunwind
# (Rust's std calls the unwinder for backtraces even with panic=abort), found in Zig's
# verbose link line of an empty PIE program. Nothing comes from the build machine's C
# library. Made once per Zig and GLIBC (a stamp in $TARGET).
GLIBC=2.31
CRT_FILES="Scrt1.o libunwind.a libc_nonshared.a libm.so.6 libpthread.so.0 libdl.so.2 librt.so.1 libld.so.2 libc.so.6"
crt_files() { # dir
	local dir=$1 work=$OUT/crt line f p stamp
	stamp="zig $(tools/zig/zig version) glibc $GLIBC"
	if [ -f "$dir/.crt-stamp" ] && [ "$(cat "$dir/.crt-stamp")" = "$stamp" ]; then return 0; fi
	rm -rf "$work"
	mkdir -p "$work" "$dir"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	line=$(cd "$work" && "$ROOT/tools/zig/zig" cc -target "x86_64-linux-gnu.$GLIBC" -fPIE -pie t.c -o t -lm -lpthread -ldl -lrt -lunwind --verbose 2>&1 | tr ' ' '\n')
	for f in $CRT_FILES; do
		p=$(printf '%s\n' "$line" | grep "/$f\$" | head -1)
		[ -n "$p" ] && [ -f "$p" ] || { echo "desktop: $f is not in zig's link line" >&2; return 1; }
		cp "$p" "$dir/$f"
		chmod u+w "$dir/$f"
	done
	# Zig builds the archives and the start file with debug info (and the build machine's paths).
	if command -v strip > /dev/null; then strip --strip-debug "$dir/Scrt1.o" "$dir/libunwind.a" "$dir/libc_nonshared.a" 2> /dev/null || true; fi
	rm -f "$dir/crti.o" "$dir/crtn.o" "$dir/libc.so"
	rm -rf "$work"
	echo "$stamp" > "$dir/.crt-stamp"
}

host() {
	blitz
	(cd "$PF/host" && "$CARGO" build --release -j6)
	mkdir -p "$TARGET"
	cp "$CARGO_TARGET_DIR/release/libhost.a" "$TARGET/libhost.a"
	# roc links a glibc executable from the inputs in main.roc only (no -lc).
	crt_files "$TARGET"
	echo "desktop: $TARGET ready"
}

build_app() { # src -> prints the binary path
	local src=$1 exe
	exe=$OUT/bin/$(basename "$src" .roc)
	mkdir -p "$OUT/bin"
	rm -f "$exe"
	"$ROC" build --output="$exe" "$src" > "$OUT/build-$(basename "$src" .roc).log" 2>&1 || { cat "$OUT/build-$(basename "$src" .roc).log" >&2; return 1; }
	echo "$exe"
}

# The compiler-rt check (scripts/desktop-crt.py): no global symbol defined strong by two of
# the Roc app and builtins, the Zig engine and Rust. The app object comes from a copy of the
# platform whose x64glibc target is `output: Archive` (roc keeps no object of an Exe build),
# in .tmp/desktop-crt/ (two levels deep, like platforms/desktop, so the package paths hold).
crt() { # app sources...; the linked binaries are $OUT/bin/<name>
	local dir=$ROOT/.tmp/desktop-crt engine args=()
	rm -rf "$dir"
	mkdir -p "$dir/targets/x64glibc"
	cp "$PF"/*.roc "$dir/"
	python3 -I - "$dir/main.roc" <<-'PY'
		import re, sys
		p = sys.argv[1]
		s = open(p).read()
		s = re.sub(r'x64glibc: \{[^}]*\}', 'x64glibc: { inputs: [app], output: Archive }', s, flags=re.S)
		open(p, 'w').write(s)
	PY
	for src in "$@"; do
		local name
		name=$(basename "$src" .roc)
		sed -e 's#platform "[^"]*"#platform "main.roc"#' -e 's#"\(\.\./\)*packages/#"../../packages/#g' "$src" > "$dir/$name.roc"
		"$ROC" build --output="$dir/$name.a" "$dir/$name.roc" > "$dir/$name.log" 2>&1 || { cat "$dir/$name.log"; return 1; }
		args+=(--app "$dir/$name.a" --bin "$OUT/bin/$name")
	done
	engine=$(find "$CARGO_TARGET_DIR/release/build" -name libshp_engine.a -printf '%T@ %p\n' | sort -n | tail -1 | cut -d' ' -f2)
	python3 -I scripts/desktop-crt.py --roc "$ROC" --host "$CARGO_TARGET_DIR/release/libhost.a" --engine "$engine" "${args[@]}"
}

test_all() {
	host
	echo "desktop: zig test of the op buffer"
	tools/zig/zig test "$PF/engine/ops.zig" --cache-dir "$OUT/zig-cache" --global-cache-dir "$OUT/zig-global-cache"
	echo "desktop: cargo test of the host"
	(cd "$PF/host" && "$CARGO" test --release -j6)
	echo "desktop: cargo test of the scheduler (shp-sched)"
	(cd "$PF/sched" && "$CARGO" test --release -j6)
	glue --check
	local fails=0 srcs=()
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		srcs+=("$1")
		local got=$OUT/$(basename "$2" .txt).out
		local code=0
		timeout 60 "$exe" --shp-check --shp-script "$2" > "$got" 2> "$got.err" || code=$?
		if [ $code -ne 0 ]; then
			echo "desktop: FAIL $1 with $2 (exit $code)"
			cat "$got" "$got.err"
			fails=$((fails + 1))
		elif ! diff -u "$3" "$got"; then
			echo "desktop: FAIL $1: the output differs from $3 (scripts/desktop.sh bless rewrites it)"
			fails=$((fails + 1))
		else
			echo "desktop: pass $1 ($(grep -c '^> ' "$got") steps; $(tail -1 "$got" | sed 's/^> //'))"
		fi
	done
	crt "${srcs[@]}" || fails=$((fails + 1))
	sched || fails=$((fails + 1))
	fiberpf || fails=$((fails + 1))
	scripted || fails=$((fails + 1))
	ui || fails=$((fails + 1))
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
		SHP_SIM_SEED=0 timeout 60 "$exe" --script "tests/desktop/sched/$name.txt" > "tests/desktop/sched/$name.expected" || echo "desktop: $name exited $? (check tests/desktop/sched/$name.expected)"
		echo "desktop: wrote tests/desktop/sched/$name.expected"
	done
	rm -f "$SCHED_BUILT"
}

# The fiber test platform (tests/desktop/fiberpf, a port of tests/dvui/fiberpf): the Roc
# app at --opt speed and dev, a Rust host on shp-sched per build, then the runs of the
# DVUI suite with their expected exit codes (3: the host's controlled fatal exit).
fiberpf() {
	local dir=$OUT/fiberpf fails=0 runs=0
	rm -rf "$dir/stage"
	mkdir -p "$dir/stage"
	cp tests/desktop/fiberpf/app.roc "$dir/stage/"
	cp -r tests/desktop/fiberpf/pf "$dir/stage/"
	python3 -I tests/desktop/fiberpf/genbig.py 1024 "$dir/stage/Big.roc"
	for opt in speed dev; do
		"$ROC" build --target=x64glibc --opt=$opt --output="$dir/app-$opt.a" "$dir/stage/app.roc" > "$dir/build-$opt.log" 2>&1 || { cat "$dir/build-$opt.log"; return 1; }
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
		local src="" key="" exe got code=0 env=()
		for e in "${UI[@]}"; do
			key=${e%% *}
			if [ "$key" = "$name" ] || [ "${key#*/}" = "$name" ]; then src=${e#* }; name=$key; break; fi
		done
		[ -n "$src" ] || { echo "desktop: no Blitz script $name"; return 2; }
		got=$OUT/ui/${name//\//-}.out
		exe=$OUT/bin/$(basename "$src" .roc)
		if [ "${built#* $src }" = "$built" ]; then
			exe=$(build_app "$src") || { echo "desktop: FAIL ui $name: $src did not build"; fails=$((fails + 1)); continue; }
			built="$built$src "
		fi
		[ -n "${BLESS:-}" ] && env=(SHP_BLESS=1)
		env "${env[@]}" SHP_ACTUAL_DIR="$OUT/ui/actual" timeout 120 "$exe" --shp-check --shp-ui "tests/desktop/$name.txt" > "$got" 2> "$got.err" || code=$?
		list+=("$name")
		if [ -n "${BLESS:-}" ]; then
			cp "$got" "tests/desktop/$name.expected"
			echo "desktop: wrote tests/desktop/$name.expected (exit $code)"
			[ $code -eq 0 ] || { grep FAIL "$got" | head -10; fails=$((fails + 1)); }
		elif [ $code -ne 0 ]; then
			echo "desktop: FAIL ui $name (exit $code)"
			grep -A8 FAIL "$got" | head -24
			tail -5 "$got.err"
			fails=$((fails + 1))
		elif ! diff -u "tests/desktop/$name.expected" "$got"; then
			echo "desktop: FAIL ui $name: the output differs from tests/desktop/$name.expected (scripts/desktop.sh bless rewrites it)"
			fails=$((fails + 1))
		else
			echo "desktop: pass ui $name ($(grep -c '^> ' "$got") steps, $(grep -c '^  ' "$got") events, $(grep -c '^> expect \(rects\|pixels\)' "$got") goldens)"
			pass=$((pass + 1))
		fi
	done
	echo "desktop: ui $pass passed, $fails failed (of ${#list[@]})"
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
	timeout 60 "$exe" prefs bare --shp-check --shp-exit-after 1500 > "$log" 2>&1 || code=$?
	cat "$log"
	[ $code -eq 0 ] || { echo "desktop: FAIL windows (exit $code)"; return 1; }
	local want
	for want in 'window 0: "Windows (prefs open)" 420x320' 'window 1: "Preferences" 300x200' 'window 2: "Bare" 240x120'; do
		grep -qF "$want" "$log" || { echo "desktop: FAIL windows: no line with $want"; return 1; }
	done
	echo "desktop: windows ok (three OS windows with their titles and sizes)"
}

# Milestone M6: the AT-SPI check (tests/desktop/a11y/run.sh) on four apps.
a11y() {
	local dir=$OUT/a11y-bin a
	mkdir -p "$dir"
	for a in examples/desktop/counter.roc:counter examples/desktop/todos.roc:todos examples/widgets/desktop.roc:widgets examples/desktop/windows.roc:windows; do
		rm -f "$dir/${a#*:}"
		"$ROC" build --output="$dir/${a#*:}" "${a%:*}" > "$OUT/a11y-build-${a#*:}.log" 2>&1 || { cat "$OUT/a11y-build-${a#*:}.log"; echo "desktop: FAIL a11y: ${a%:*} did not build"; return 1; }
	done
	sh tests/desktop/a11y/run.sh "$dir"
}

# The window smoke check: open, first frame, 3 s idle, close (self-closing, no input).
window_check() {
	local src=${1:-examples/desktop/todos.roc} exe log=$OUT/window.log code=0
	exe=$(build_app "$src") || return 1
	mkdir -p "$ROOT/.tmp/screens/blitz-m2"
	timeout 60 "$exe" --shp-check --shp-exit-after 3000 --shp-screenshot "$ROOT/.tmp/screens/blitz-m2/$(basename "$src" .roc)-window.png" > "$log" 2>&1 || code=$?
	cat "$log"
	[ $code -eq 0 ] || { echo "desktop: FAIL window $src (exit $code)"; return 1; }
	# Idle: at most 150 ms of CPU and 5 frames in the 3 s after the first frame.
	local cpu frames
	cpu=$(sed -n 's/.*idle 3000 ms after the first frame: \([0-9]*\) ms CPU, \([0-9]*\) frames.*/\1/p' "$log")
	frames=$(sed -n 's/.*idle 3000 ms after the first frame: \([0-9]*\) ms CPU, \([0-9]*\) frames.*/\2/p' "$log")
	if [ -z "$cpu" ] || [ "$cpu" -gt 150 ] || [ "$frames" -gt 5 ]; then
		echo "desktop: FAIL window $src: not idle (CPU ${cpu:-?} ms, ${frames:-?} frames in 3 s)"
		return 1
	fi
	echo "desktop: window $src ok (idle: $cpu ms CPU, $frames frames in 3 s)"
}

bless() {
	host
	for entry in "${APPS[@]}"; do
		set -- $entry
		local exe
		exe=$(build_app "$1")
		timeout 60 "$exe" --shp-check --shp-script "$2" > "$3" || echo "desktop: $1 exited $? (check $3)"
		echo "desktop: wrote $3"
	done
	BLESS=1 ui
}

case ${1:-} in
glue) shift; glue "$@" ;;
blitz) blitz ;;
host) host ;;
test) test_all ;;
crt) shift; crt "$@" ;;
bless) bless ;;
sched) shift; host > /dev/null; sched "$@" ;;
bless-sched) shift; host > /dev/null; bless_sched "$@" ;;
fiberpf) fiberpf ;;
scripted) scripted ;;
real) shift; host > /dev/null; real ;;
net) net ;;
ui) shift; host > /dev/null; ui "$@" ;;
run) shift; host > /dev/null; run_app "$@" ;;
window) shift; host > /dev/null; window_check "$@" ;;
windows) host > /dev/null; windows_check ;;
a11y) host > /dev/null; a11y ;;
*) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
