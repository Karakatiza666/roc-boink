#!/usr/bin/env bash
# The desktop platform's release SDK (docs/gpu/blitz-design.md 2.7 and 10, milestone M6).
#
# The SDK carries a prebuilt host, so an app author needs `roc` only: no Rust, no Zig, no
# checkout. `libhost.a` is the Rust host with the Zig engine bundled, built with the `dist`
# profile (opt-level "s", fat LTO, panic=abort; platforms/desktop/host/Cargo.toml); the C
# runtime is hermetic (Zig's PIE start file, glibc 2.31 stub libraries, LLVM's libunwind:
# scripts/desktop.sh crt_files). Executables run on any x86_64 Linux with glibc 2.31 or
# newer and need only libc, libm, libpthread, libdl and librt at run time; Wayland, X11,
# xkbcommon, Vulkan or GL and fontconfig are loaded when there.
#
#   scripts/package-desktop.sh sdk [VERSION] [OUT_DIR]
#       dist/desktop-VERSION/boink-desktop-sdk-VERSION-x86_64-linux.tar.gz, laid out as
#       the repository, so the examples' headers work unchanged:
#         platforms/desktop/     the platform: its Roc modules (the tracked platforms/desktop/*.roc),
#                                its flavors (every row of `boink flavor --list
#                                --platform=desktop` but test-only ones (axis nosets), made
#                                by scripts/desktop.sh flavors with the SDK's boink: ops.roc,
#                                keep.roc for dev mode's kept model, ops_keep.roc, and
#                                ops_dev.roc, ops_keep_dev.roc for dev mode level 2) and
#                                targets/x64glibc (libhost.a, Scrt1.o, libunwind.a, the libc
#                                stubs); targets/dev/x64glibc: the same with the dev host
#                                (cargo feature `dev`: new markup with no build, D3)
#         bin/boink               the template compiler (zig/boink, static, x86_64 baseline)
#         bin/boink-build          builds an app as scripts/desktop.sh build does: boink for a
#                                directory with .boink templates, the `ops` flavor by what
#                                the app exposes; `keep` or `ops_keep` only with
#                                BOINK_DEV_KEEP=1
#                                (platforms/desktop/sdk/boink-build)
#         packages/core, packages/html, packages/ui   the Roc packages (with their CSS)
#         examples/desktop/      counter, todos (Tailwind), windows, todomvc_tpl (TodoMVC
#                                from a template); examples/widgets
#         THIRD_PARTY_LICENSES.md, README.md
#       No other .roc goes in: one there (spec.roc, a test's leftover) fails the packaging.
#       SKIP_BUILD=1 reuses the last build (`build`).
#   scripts/package-desktop.sh build [STEP...]
#       the builds sdk packs, each in its own capped scope (600 s), in this order: blitz (the
#       patched Blitz sources), dev-host (the dist profile with the cargo feature `dev`),
#       host (the dist profile), crt (scripts/desktop.sh crt-files: the C runtime files), boink.
#       No STEP: all of them. When all of them do not fit one 600 s job (a cold target
#       directory), run the steps as separate jobs, then SKIP_BUILD=1 ... sdk (scripts/ci.sh
#       desktop-release-smoke does).
#   scripts/package-desktop.sh steps
#       the build steps, in order, one a line.
#   scripts/package-desktop.sh smoke [VERSION]
#       sdk, then the release smoke test in a fresh directory with roc alone on PATH (PATH
#       is a directory holding roc only: no cargo, rustc, zig, cc or ld): unpack the archive, `roc build` counter, todos and windows
#       against it, run the counter's M0 script (tests/desktop/m0) and a harness script of
#       todos on Blitz against the expected output; bin/boink-build of todomvc_tpl (boink and the
#       `ops` flavor) and of its plain flavor (BOINK_FLAVOR=view), both run with the sets
#       script (tests/desktop/sets/todomvc.txt) under the debug check: the ops flavor calls
#       fewer holes; bin/boink-build of todos with BOINK_DEV_KEEP=1 (the `keep` flavor) and dev
#       mode's kept model (tests/desktop/dev/keep-save.txt, keep-load.txt), and without it (the
#       plain platform: "model not saved: no keep"); bin/boink of todomvc_tpl on the
#       `ops_dev` flavor (the dev host) swaps in new markup from a dev-specs file; check what the executables need at run
#       time (NEEDED: libc, libm, libpthread, libdl, librt only), that they carry no debug
#       info and no build-machine path; with a display, the windows example opens its three
#       OS windows and closes itself. Prints the sizes.
#   scripts/package-desktop.sh sizes
#       the size of libhost.a (release and dist profiles) and of the counter linked with
#       each, unstripped and stripped (the numbers in blitz-design.md 12, M6).
#
# Needs: the repo's tools/zig/zig and tools/roc/roc, cargo (~/.cargo/bin), python3, tar,
# binutils (strip, readelf). Every build runs in a capped scope (systemd-run, MemoryMax=16G,
# no swap, at most 600 s: CAP_TIMEOUT, which may only be lower); TMPDIR is .tmp/tmp.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export TMPDIR=$ROOT/.tmp/tmp
mkdir -p "$TMPDIR"
ROC=${ROC:-$ROOT/tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/desktop/target}
PF=platforms/desktop
REL=$ROOT/.tmp/desktop-release
CAP_TIMEOUT=${CAP_TIMEOUT:-600}
case $CAP_TIMEOUT in '' | *[!0-9]*) echo "package-desktop: CAP_TIMEOUT=$CAP_TIMEOUT is not a number of seconds" >&2; exit 2 ;; esac
[ "$CAP_TIMEOUT" -le 600 ] || { echo "package-desktop: CAP_TIMEOUT=$CAP_TIMEOUT is over the 600 s one job may take; split the job (scripts/package-desktop.sh build STEP)" >&2; exit 2; }
cap() { systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout "$CAP_TIMEOUT" "$@"; }
# The C runtime files (scripts/desktop.sh crt_files makes them in the target directory).
CRT_FILES="Scrt1.o libunwind.a libc_nonshared.a libm.so.6 libpthread.so.0 libdl.so.2 librt.so.1 libld.so.2 libc.so.6"

# The builds of the SDK, one capped scope each (`build`). The hosts use the dist profile with
# source paths remapped, so no build-machine path is in them.
BUILD_STEPS="blitz dev-host host crt boink"
dist_cargo() { # cargo build options...
	local remap="--remap-path-prefix=$ROOT=/boink --remap-path-prefix=$HOME/.cargo=/cargo --remap-path-prefix=$HOME/.rustup=/rustup"
	(cd "$PF/host" && CARGO_ENCODED_RUSTFLAGS=$(printf '%s' "$remap" | tr ' ' '\037') cap "$CARGO" build --profile dist -j6 "$@" >&2)
}
build_step() { # step
	case $1 in
	blitz) cap env CARGO="$CARGO" scripts/desktop.sh blitz >&2 ;;
	# The two hosts share target/dist: each is copied out as soon as it is built (the
	# dev host: the cargo feature `dev`, for ops_dev.roc and ops_keep_dev.roc). The plain one
	# last, so target/dist/libhost.a is the plain host after a whole build (`sizes`).
	dev-host | host)
		dist_cargo $([ "$1" = host ] || echo --features dev) || return 1
		mkdir -p "$REL/$1"
		cp "$CARGO_TARGET_DIR/dist/libhost.a" "$REL/$1/libhost.a"
		;;
	crt) cap scripts/desktop.sh crt-files >&2 ;;
	boink) boink_dist ;;
	*) echo "package-desktop: no build step $1 (steps: $BUILD_STEPS)" >&2; return 2 ;;
	esac
}
build() { # [step...]
	local s
	[ $# -gt 0 ] || set -- $BUILD_STEPS
	for s in "$@"; do
		echo "[package-desktop] build $s" >&2
		build_step "$s" || { echo "package-desktop: build step $s failed" >&2; return 1; }
	done
}

# boink for the SDK: static (no libc), the x86_64 baseline CPU, ReleaseSafe, symbols
# stripped. Built from zig/boink into $REL/boink with its own cache. The frontend schemas
# are modules (build.zig addSchemas).
boink_dist() {
	rm -rf "$REL/boink"
	mkdir -p "$REL/boink/bin"
	cap "$ROOT/tools/zig/zig" build-exe -OReleaseSafe -target x86_64-linux -mcpu=baseline --dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink \
		-Mroot="$ROOT/zig/boink/src/main.zig" -Mcore_boink="$ROOT/packages/core/boink.zon" -Mhtml_boink="$ROOT/packages/html/boink.zon" -Mdvui_boink="$ROOT/packages/dvui/boink.zon" -Mmacos_boink="$ROOT/packages/macos/boink.zon" \
		-femit-bin="$REL/boink/bin/boink" --cache-dir "$REL/boink-cache" --global-cache-dir "$ROOT/.tmp/desktop/zig-global-cache" >&2 \
		|| { echo "package-desktop: boink did not build" >&2; return 1; }
	strip "$REL/boink/bin/boink"
}

# Strip the debug info of every member of an archive (Zig's and std's objects carry it).
strip_archive() { # lib.a
	local lib=$1 work=$REL/strip
	rm -rf "$work"
	mkdir -p "$work"
	python3 -I - "$lib" "$work" <<'PY'
import os, sys
lib, out = sys.argv[1:]
data = open(lib, "rb").read()
assert data[:8] == b"!<arch>\n", "not an ar archive"
at, longnames, n = 8, b"", 0
while at + 60 <= len(data):
    hdr = data[at:at + 60]
    name = hdr[:16].decode().rstrip()
    size = int(hdr[48:58].decode().strip())
    body = data[at + 60:at + 60 + size]
    at += 60 + size + (size & 1)
    if name == "//":
        longnames = body
        continue
    if name in ("/", "/SYM64/"):
        continue
    if name.startswith("/") and name[1:].isdigit():
        off = int(name[1:])
        name = longnames[off:longnames.index(b"\n", off)].decode()
    name = os.path.basename(name.rstrip("/"))
    n += 1
    open(os.path.join(out, "%05d_%s" % (n, name)), "wb").write(body)
PY
	strip --strip-debug "$work"/*
	rm -f "$lib"
	(cd "$work" && ar rcs "$lib" ./*)
	rm -rf "$work"
}

licenses() { # out
	local out=$1
	{
		echo "# Third-party licenses"
		echo
		echo "A Boink desktop executable contains code from the projects below. The Rust"
		echo "crates (with their licenses as their authors declare them) are listed from"
		echo "\`cargo metadata\` of the host; their full license texts are in each crate's source."
		echo
		echo "## Rust crates linked into libhost.a"
		echo
		echo "| Crate | Version | License |"
		echo "|---|---|---|"
		(cd "$PF/host" && "$CARGO" metadata --format-version 1 --offline --filter-platform x86_64-unknown-linux-gnu 2> /dev/null) | python3 -I -c '
import json, sys
m = json.load(sys.stdin)
ids = set()
res = m.get("resolve") or {}
for n in res.get("nodes", []):
    ids.add(n["id"])
for p in sorted(m["packages"], key=lambda p: (p["name"], p["version"])):
    if p["id"] in ids and p["name"] not in ("boink-desktop-host", "boink-sched"):
        print("| %s | %s | %s |" % (p["name"], p["version"], p.get("license") or "see the crate"))
'
		echo
		echo "## Noto Sans (SIL Open Font License 1.1; the bundled UI font, Latin subsets)"
		echo
		echo '```'
		cat "$PF/host/fonts/OFL.txt"
		echo '```'
		echo
		echo "## Zig standard library and compiler_rt (MIT; the engine is Zig)"
		echo
		echo '```'
		cat tools/zig/LICENSE 2> /dev/null || echo "MIT License, Copyright (c) Zig contributors"
		echo '```'
		echo
		echo "## LLVM libunwind (Apache-2.0 WITH LLVM-exception; targets/x64glibc/libunwind.a, built by Zig)"
		echo
		echo "## glibc stub libraries (targets/x64glibc/*.so.*): symbol tables made by Zig, no glibc code; the"
		echo "## executable uses the system's glibc (LGPL-2.1-or-later) at run time."
		echo
		echo "## Roc builtins (UPL-1.0): https://github.com/roc-lang/roc/blob/main/LICENSE"
	} > "$out"
}

sdk() {
	local version=${1:-0.0.1} out=${2:-dist/desktop-${1:-0.0.1}}
	local name="boink-desktop-sdk-$version-x86_64-linux"
	local stage="$REL/$name"
	[ -n "${SKIP_BUILD:-}" ] || build || exit 1
	[ -f "$REL/host/libhost.a" ] || { echo "package-desktop: no dist build of the host ($REL/host/libhost.a)" >&2; exit 1; }
	[ -f "$REL/dev-host/libhost.a" ] || { echo "package-desktop: no dist build of the dev host ($REL/dev-host/libhost.a)" >&2; exit 1; }
	[ -x "$REL/boink/bin/boink" ] || boink_dist || exit 1
	rm -rf "$stage"
	mkdir -p "$stage/$PF/targets/x64glibc" "$stage/$PF/targets/dev/x64glibc" "$stage/packages" "$stage/examples/desktop/todomvc_tpl" "$stage/examples/widgets" "$stage/bin"
	# The platform's .roc files, exactly: its tracked modules and the release flavors
	# (gitignored; made from main.roc by `boink flavor`, the SDK's boink). The flavors are
	# the rows of `boink flavor --list --platform=desktop` with axes but no test-only axis
	# (nosets); test files left in $PF (spec.roc, spec_ops.roc, edits_mutant.roc) stay out.
	local boink=$REL/boink/bin/boink mods flavors f axes
	mods=$(git ls-files -- ":(glob)$PF/*.roc")
	[ -n "$mods" ] || { echo "package-desktop: no tracked $PF/*.roc (git ls-files)" >&2; exit 1; }
	flavors=$("$boink" flavor --list --platform=desktop | while read -r f axes; do
		case " $axes " in "  ") ;; *" nosets "*) ;; *) echo "$PF/$f" ;; esac
	done)
	[ -n "$flavors" ] || { echo "package-desktop: no flavor in boink flavor --list --platform=desktop" >&2; exit 1; }
	BOINK=$boink scripts/desktop.sh flavors > /dev/null
	for f in $mods $flavors; do cp "$f" "$stage/$PF/"; done
	# Nothing else: every .roc of the stage's platform is one of those.
	local want got
	want=$(for f in $mods $flavors; do echo "${f#$PF/}"; done | sort)
	got=$(cd "$stage/$PF" && find . -name '*.roc' | sed 's#^\./##' | sort)
	if [ "$got" != "$want" ]; then
		echo "package-desktop: the stage's $PF has .roc files that are not the platform's modules and release flavors:" >&2
		diff <(echo "$want") <(echo "$got") >&2 || true
		exit 1
	fi
	cp "$REL/boink/bin/boink" "$PF/sdk/boink-build" "$stage/bin/"
	cp "$REL/host/libhost.a" "$stage/$PF/targets/x64glibc/libhost.a"
	chmod u+w "$stage/$PF/targets/x64glibc/libhost.a"
	strip_archive "$stage/$PF/targets/x64glibc/libhost.a"
	cp "$REL/dev-host/libhost.a" "$stage/$PF/targets/dev/x64glibc/libhost.a"
	chmod u+w "$stage/$PF/targets/dev/x64glibc/libhost.a"
	strip_archive "$stage/$PF/targets/dev/x64glibc/libhost.a"
	for f in $CRT_FILES; do
		cp "$PF/targets/x64glibc/$f" "$stage/$PF/targets/x64glibc/"
		cp "$PF/targets/x64glibc/$f" "$stage/$PF/targets/dev/x64glibc/"
	done
	for p in core html ui; do
		mkdir -p "$stage/packages/$p"
		cp packages/$p/*.roc "$stage/packages/$p/"
		cp packages/$p/*.css "$stage/packages/$p/" 2> /dev/null || true
	done
	# TestHost and test-only modules stay: the packages' own expects use them.
	cp examples/desktop/counter.roc examples/desktop/todos.roc examples/desktop/todos.css examples/desktop/tw.css examples/desktop/windows.roc "$stage/examples/desktop/"
	cp examples/desktop/todomvc_tpl/app.roc examples/desktop/todomvc_tpl/TodoMvc.boink "$stage/examples/desktop/todomvc_tpl/"
	cp examples/widgets/Widgets.roc examples/widgets/desktop.roc "$stage/examples/widgets/"
	licenses "$stage/THIRD_PARTY_LICENSES.md"
	cat > "$stage/README.md" <<EOF
# Boink desktop $version (x86_64 Linux, glibc 2.31 or newer)

Roc apps with \`packages/html\` views, rendered by Blitz (Stylo, Taffy, Parley, Vello on
wgpu), several windows, accessibility over AT-SPI, and IO on threads (HTTP(S),
WebSockets, files, processes). You need \`roc\` only
($(grep -o 'nightly-[0-9a-z-]*' $PF/main.roc | head -1)); the host is prebuilt.

    cd examples/desktop
    roc build counter.roc && ./counter
    roc build windows.roc && ./windows prefs bare      # three windows
    cd ../widgets && roc build desktop.roc && ./desktop
    cd ../desktop/todomvc_tpl && ../../../bin/boink-build app.roc && ./app   # a template app

Template apps (\`.boink\` files next to the app, docs: the Boink repository's
docs/TEMPLATES_DESIGN.md) are built with \`bin/boink-build APP.roc [roc build options]\`: it runs
\`bin/boink\` (the template compiler, prebuilt) and, for an app that exposes \`ops\`, the
\`ops\` flavor of the platform (\`platforms/desktop/ops.roc\`: the op list with the
templates' read and write sets, so an update calls only the holes that read what it
wrote). With \`BOINK_DEV_KEEP=1\`, an app that exposes \`keep\` (\`examples/desktop/todos.roc\`)
gets the \`keep\` flavor (\`keep.roc\`; \`ops_keep.roc\` with \`ops\` too): in dev mode its model
is saved with \`keep.save\` when the app is ended for a rebuild and loaded with \`keep.load\`
after \`init!\` in the next build. Without it the plain platform ignores \`keep\`.
\`BOINK_FLAVOR=view bin/boink-build ...\` builds the plain flavor. \`ops_dev.roc\` and
\`ops_keep_dev.roc\` are the \`ops\` flavors on the dev host (\`targets/dev/\`): an app built
on them takes new markup from a \`dev-specs\` file with no build (dev mode level 2). An app without
templates, \`ops\` or \`keep\` is built by \`roc build\` as usual.

An app's header (paths relative to the app):

    app [Model, init!, view] {
        core: "<sdk>/packages/core/main.roc",
        html: "<sdk>/packages/html/main.roc",
        pf: platform "<sdk>/platforms/desktop/main.roc",
    }

Executables need libc, libm, libpthread, libdl and librt at run time; Wayland or X11,
Vulkan or OpenGL, fontconfig and AT-SPI are used when present. \`roc build\` keeps
symbols: \`strip\` an executable before shipping it. The host's options:
\`--boink-size WxH\`, \`--boink-check\` (render law and convention checks), \`--boink-run\` (no
window: command-line tools), \`--boink-ui FILE\` (the headless test harness). Licenses of
the code inside an executable: THIRD_PARTY_LICENSES.md.
EOF
	mkdir -p "$out"
	out=$(cd "$out" && pwd)
	tar -C "$REL" -czf "$out/$name.tar.gz" "$name"
	echo "[package-desktop] $out/$name.tar.gz ($(du -h "$out/$name.tar.gz" | cut -f1)); libhost.a $(du -h "$stage/$PF/targets/x64glibc/libhost.a" | cut -f1)" >&2
	printf '%s\n' "$out/$name.tar.gz"
}

smoke() {
	local version=${1:-0.0.0-smoke}
	local archive
	archive=$(sdk "$version" "$REL/dist")
	local dir=$REL/smoke.$$
	rm -rf "$dir"
	mkdir -p "$dir/bin"
	[ -n "${KEEP:-}" ] || trap 'rm -rf "$dir"' RETURN
	tar -C "$dir" -xzf "$archive"
	local top="$dir/boink-desktop-sdk-$version-x86_64-linux"
	local fails=0
	bad() { echo "[release-smoke] FAIL: $*"; fails=$((fails + 1)); }
	# roc alone: PATH has roc and nothing else (no cargo, rustc, zig, cc or ld).
	ln -s "$ROC" "$dir/bin/roc"
	local path="$dir/bin"
	local app exe
	for app in examples/desktop/counter examples/desktop/todos examples/desktop/windows; do
		exe=$top/$app
		if (cd "$(dirname "$exe")" && cap env -i PATH="$path" HOME="$HOME" TMPDIR="$TMPDIR" roc build --opt=speed "$(basename "$app").roc" > "$dir/$(basename "$app").build" 2>&1) && [ -x "$exe" ]; then
			echo "[release-smoke] roc build $app.roc: $(du -h "$exe" | cut -f1) ($(strip -o "$exe.stripped" "$exe" && du -h "$exe.stripped" | cut -f1) stripped)"
		else
			bad "roc build $app.roc"
			tail -15 "$dir/$(basename "$app").build"
		fi
	done
	exe=$top/examples/desktop/counter
	if [ -x "$exe" ]; then
		local got=$dir/counter.out
		if (cd / && timeout 60 "$exe" --boink-check --boink-script "$ROOT/tests/desktop/m0/counter.txt" > "$got" 2> "$got.err") && diff -u tests/desktop/m0/counter.expected "$got" > /dev/null; then
			echo "[release-smoke] counter: the M0 script's output equals tests/desktop/m0/counter.expected"
		else
			bad "counter: the M0 script"
			diff -u tests/desktop/m0/counter.expected "$got" | head -20
			tail -5 "$got.err"
		fi
		local need
		need=$(readelf -d "$exe" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort | tr '\n' ' ')
		local n
		for n in $need; do
			case $n in libc.so.6 | libm.so.6 | libpthread.so.0 | libdl.so.2 | librt.so.1 | ld-linux-x86-64.so.2) ;; *) bad "counter needs $n at run time" ;; esac
		done
		echo "[release-smoke] counter needs: $need"
		local dsize
		dsize=$(readelf -S -W "$exe" | awk '$2 == ".debug_info" { print $6 }')
		if [ -n "$dsize" ] && [ "$((16#$dsize))" -ne 0 ]; then bad "counter has debug info ($((16#$dsize)) bytes of .debug_info)"; fi
		if grep -aq "$ROOT" "$exe"; then bad "counter contains the build machine's path $ROOT"; fi
		if grep -aq "$HOME/.cargo" "$exe"; then bad "counter contains the build machine's path $HOME/.cargo"; fi
		local maxver
		maxver=$(objdump -T "$exe" 2> /dev/null | grep -o 'GLIBC_[0-9.]*' | sort -t. -k1,1 -k2,2n -k3,3n -u | tail -1)
		echo "[release-smoke] counter: newest glibc symbol version $maxver"
	fi
	exe=$top/examples/desktop/todos
	if [ -x "$exe" ]; then
		local got=$dir/todos.out
		# (From the checkout: the script writes its screenshots to .tmp/screens.)
		if (cd "$ROOT" && timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/desktop/m2/todos.txt" > "$got" 2> "$got.err") && diff -u tests/desktop/m2/todos.expected "$got" > /dev/null; then
			echo "[release-smoke] todos: the harness script tests/desktop/m2/todos.txt on Blitz passes"
		else
			bad "todos: tests/desktop/m2/todos.txt"
			diff -u tests/desktop/m2/todos.expected "$got" | head -20
			tail -5 "$got.err"
		fi
	fi
	# Dev mode level 3 with the SDK: bin/boink-build with BOINK_DEV_KEEP=1 gives todos (it
	# exposes `keep`) the keep flavor; its model goes through roc_keep_save to a model file and
	# back through roc_keep_load in the next run (the harness scripts of scripts/desktop.sh dev).
	exe=$top/examples/desktop/todos-keep
	if (cd "$top/examples/desktop" && cap env -i PATH="$path" HOME="$HOME" TMPDIR="$TMPDIR" BOINK_DEV_KEEP=1 "$top/bin/boink-build" todos.roc --output="$exe" > "$dir/todos-keep.build" 2>&1) && [ -x "$exe" ]; then
		local st=$dir/keep/dev-state code=0
		(cd "$ROOT" && BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/desktop/dev/keep-save.txt" > "$dir/keep-save.out" 2> "$dir/keep-save.err") || code=$?
		[ $code -eq 0 ] && (cd "$ROOT" && BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/desktop/dev/keep-load.txt" > "$dir/keep-load.out" 2> "$dir/keep-load.err") || code=$?
		if [ $code -eq 0 ] && grep -q 'dev: model kept' "$dir/keep-load.err"; then
			echo "[release-smoke] bin/boink-build todos.roc (keep flavor): the model kept over a restart ($(grep -o 'model kept ([0-9]* bytes)' "$dir/keep-load.err"))"
		else
			bad "todos on the keep flavor: the kept model (exit $code)"
			grep -h -A3 FAIL "$dir/keep-save.out" "$dir/keep-load.out" 2> /dev/null | head -12
			grep -h 'dev:' "$dir/keep-save.err" "$dir/keep-load.err" 2> /dev/null | head
		fi
	else
		bad "bin/boink-build todos.roc (keep flavor)"
		tail -15 "$dir/todos-keep.build"
	fi
	# Without BOINK_DEV_KEEP the same todos builds on the plain platform (S7): no model file.
	exe=$top/examples/desktop/todos-plain
	if (cd "$top/examples/desktop" && cap env -i PATH="$path" HOME="$HOME" TMPDIR="$TMPDIR" "$top/bin/boink-build" todos.roc --output="$exe" > "$dir/todos-plain.build" 2>&1) && [ -x "$exe" ]; then
		local stp=$dir/plain/dev-state code=0
		(cd "$ROOT" && BOINK_DEV_STATE="$stp" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/desktop/dev/keep-save.txt" > "$dir/plain-save.out" 2> "$dir/plain-save.err") || code=$?
		if grep -q '^\[host\] dev: model not saved: no keep$' "$dir/plain-save.err" && [ ! -e "$stp.model" ]; then
			echo "[release-smoke] bin/boink-build todos.roc (no BOINK_DEV_KEEP): the plain platform (model not saved: no keep)"
		else
			bad "bin/boink-build todos.roc chose keep without BOINK_DEV_KEEP (exit $code)"
			grep -h 'dev:' "$dir/plain-save.err" 2> /dev/null | head
		fi
	else
		bad "bin/boink-build todos.roc (plain platform)"
		tail -15 "$dir/todos-plain.build"
	fi
	# A template app with the ops flavor (bin/boink-build: bin/boink and platforms/desktop/ops.roc),
	# then its plain flavor; both run the sets script under the debug check. The ops flavor
	# skips the holes its read sets rule out, so it calls fewer.
	local tdir=$top/examples/desktop/todomvc_tpl f calls_ops= calls_view=
	for f in ops view; do
		exe=$tdir/app-$f
		if (cd "$tdir" && cap env -i PATH="$path" HOME="$HOME" TMPDIR="$TMPDIR" BOINK_FLAVOR=$f "$top/bin/boink-build" app.roc --output="$exe" > "$dir/todomvc_tpl-$f.build" 2>&1) && [ -x "$exe" ]; then
			echo "[release-smoke] bin/boink-build examples/desktop/todomvc_tpl/app.roc ($f flavor): $(du -h "$exe" | cut -f1)"
		else
			bad "bin/boink-build todomvc_tpl ($f flavor)"
			tail -15 "$dir/todomvc_tpl-$f.build"
			continue
		fi
		local got=$dir/todomvc_tpl-$f.out code=0
		(cd "$ROOT" && cap env BOINK_ALLOC_TAG=$f BOINK_UI_TRACE="$dir/todomvc_tpl-$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/desktop/sets/todomvc.txt" > "$got" 2> "$got.err") || code=$?
		if [ $code -ne 0 ]; then
			bad "todomvc_tpl ($f flavor): tests/desktop/sets/todomvc.txt (exit $code)"
			grep -A3 FAIL "$got" | head -12
			continue
		fi
		local c
		c=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/todomvc_tpl-$f.trace")
		if [ $f = ops ]; then calls_ops=$c; else calls_view=$c; fi
	done
	if [ -n "$calls_ops" ] && [ -n "$calls_view" ]; then
		if [ "$calls_ops" -lt "$calls_view" ]; then
			echo "[release-smoke] todomvc_tpl: the sets script passes on both flavors (and their allocation limits); hole calls $calls_ops with the ops flavor, $calls_view without"
		else
			bad "todomvc_tpl: the ops flavor calls $calls_ops holes, the plain one $calls_view (the ops flavor was not used)"
		fi
	fi
	# Dev mode level 2 with the SDK: todomvc_tpl built by bin/boink on the ops_dev flavor (the
	# dev host in targets/dev/); a dev-specs file there at the start (the h1 text "my todos",
	# made by tests/desktop/dev/specs.zig with boink's encoder) is swapped in with no build.
	exe=$tdir/app-dev
	if (cd "$tdir" && cap env -i PATH="$path" HOME="$HOME" TMPDIR="$TMPDIR" "$top/bin/boink" build --roc=roc --replace-dep "$top/$PF/main.roc" "$top/$PF/ops_dev.roc" --output="$exe" app.roc > "$dir/todomvc_tpl-dev.build" 2>&1) && [ -x "$exe" ]; then
		local sd=$dir/dev-specs tool=$REL/specs-tool
		mkdir -p "$sd/state"
		sed 's#<h1>todos</h1>#<h1>my todos</h1>#' "$tdir/TodoMvc.boink" > "$sd/TodoMvc.boink"
		printf '%s\n' 'args "0"' 'expect count ".todo-list li" 0' 'until 20000 expect text h1 "my todos"' 'type .new-todo "milk"' 'key Enter' 'expect count ".todo-list li" 1' > "$sd/specs.txt"
		code=0
		cap "$ROOT/tools/zig/zig" build-exe -OReleaseSafe --dep markup -Mroot=tests/desktop/dev/specs.zig --dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink -Mmarkup=zig/boink/src/markup.zig \
			-Mcore_boink=packages/core/boink.zon -Mhtml_boink=packages/html/boink.zon -Mdvui_boink=packages/dvui/boink.zon -Mmacos_boink=packages/macos/boink.zon -femit-bin="$tool" \
			--cache-dir "$REL/zig-cache" --global-cache-dir "$ROOT/.tmp/desktop/zig-global-cache" > "$sd/tool.log" 2>&1 \
			&& "$top/bin/boink" emit "$sd/TodoMvc.boink" > "$sd/TodoMvc.roc" \
			&& "$tool" "$tdir/.boink/app/TodoMvc.roc" "$sd/TodoMvc.roc" 1 1 "$sd/state/dev-specs" 2>> "$sd/tool.log" || code=$?
		[ $code -eq 0 ] && (cd "$ROOT" && cap env BOINK_DEV_STATE="$sd/state/dev-state" BOINK_DEV_BUILD=1 timeout 60 "$exe" --boink-check --boink-ui "$sd/specs.txt" > "$sd/out" 2> "$sd/err") || code=$?
		if [ $code -eq 0 ] && grep -q '\[host\] dev: markup 1 swapped' "$sd/err"; then
			echo "[release-smoke] bin/boink todomvc_tpl (ops_dev flavor, the dev host): new markup swapped in with no build ($(grep -o 'markup 1 swapped ([0-9]* ops)' "$sd/err"))"
		else
			bad "todomvc_tpl on the ops_dev flavor: the dev-specs swap (exit $code)"
			cat "$sd/tool.log"
			grep -h -A3 FAIL "$sd/out" 2> /dev/null | head -12
			grep -h 'dev:\|check:\|live' "$sd/err" 2> /dev/null | head
		fi
	else
		bad "bin/boink build todomvc_tpl (ops_dev flavor)"
		tail -15 "$dir/todomvc_tpl-dev.build"
	fi
	if grep -aq "$ROOT" "$top/bin/boink"; then bad "bin/boink contains the build machine's path $ROOT"; fi
	exe=$top/examples/desktop/windows
	if [ -x "$exe" ] && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }; then
		local log=$dir/windows.log
		if (cd / && timeout 60 "$exe" prefs bare --boink-check --boink-exit-after 1000 > "$log" 2>&1) && grep -q 'window 2: "Bare"' "$log"; then
			echo "[release-smoke] windows: three OS windows opened, idle, closed ($(grep -o 'first frame at [0-9]* ms' "$log"))"
		else
			bad "windows in a window"
			tail -8 "$log"
		fi
	fi
	if [ $fails -ne 0 ]; then
		echo "[release-smoke] $fails failure(s)"
		return 1
	fi
	echo "[release-smoke] all passed: $(basename "$archive") ($(du -h "$archive" | cut -f1)) builds and runs its examples with roc alone"
}

sizes() {
	local lib exe w
	w=$REL/sizes
	rm -rf "$w"
	mkdir -p "$w"
	for prof in release dist; do
		lib=$CARGO_TARGET_DIR/$prof/libhost.a
		[ -f "$lib" ] || { echo "sizes: no $lib"; continue; }
		cp "$lib" "$w/libhost-$prof.a"
		chmod u+w "$w/libhost-$prof.a"
		echo "libhost.a ($prof): $(stat -c %s "$lib") bytes"
		strip_archive "$w/libhost-$prof.a"
		echo "libhost.a ($prof, debug info stripped): $(stat -c %s "$w/libhost-$prof.a") bytes"
	done
}

cmd=${1:-}
shift || true
case $cmd in
sdk) sdk "$@" ;;
build) build "$@" ;;
steps) printf '%s\n' $BUILD_STEPS ;;
smoke) smoke "$@" ;;
sizes) sizes ;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
