#!/usr/bin/env bash
# The Blitz platform's release SDK (docs/gpu/blitz-design.md 2.7 and 10, milestone M6).
#
# The SDK carries a prebuilt host, so an app author needs `roc` only: no Rust, no Zig, no
# checkout. `libhost.a` is the Rust host with the Zig engine bundled, built with the `dist`
# profile (opt-level "s", fat LTO, panic=abort; platforms/blitz/host/Cargo.toml); the C
# runtime is hermetic (Zig's PIE start file, glibc 2.31 stub libraries, LLVM's libunwind:
# scripts/blitz.sh crt_files). Executables run on any x86_64 Linux with glibc 2.31 or
# newer and need only libc, libm, libpthread, libdl and librt at run time; Wayland, X11,
# xkbcommon, Vulkan or GL and fontconfig are loaded when there.
#
#   scripts/package-blitz.sh sdk [VERSION] [OUT_DIR]
#       dist/blitz-VERSION/roc-boink-blitz-VERSION-x86_64-linux.tar.gz, laid out as
#       the repository (platforms/blitz and examples/ at their places, so an example names
#       the platform by the same relative path). It holds no Roc package: core, html and
#       ui (roc-boink-core, roc-boink-html, roc-boink-html-widgets) are the release's URL
#       bundles, and every header of the SDK (the platform and its flavors, the examples)
#       names each package it uses by its release URL, the one spelling of core in a
#       release (one-core rule, scripts/release.sh). The URLs come from the manifest.json
#       of scripts/release.sh in RELEASE_DIR (default dist/VERSION, release.sh's out_dir):
#       no manifest, a manifest of another version, a bundle missing from it or from
#       RELEASE_DIR, or one whose bytes are not the manifest's fails the packing, and so does
#       a header of the stage with a path to a package. The first build of an SDK app
#       downloads the bundles (the network); then Roc's cache serves them by hash.
#         platforms/blitz/       the platform: its Roc modules (the tracked platforms/blitz/*.roc),
#                                its flavors (every row of `boink flavor --list
#                                --platform=blitz` but test-only ones (axis nosets), made
#                                by scripts/blitz.sh flavors with the SDK's boink: ops.roc,
#                                keep.roc for dev mode's kept model, ops_keep.roc, and
#                                ops_dev.roc, ops_keep_dev.roc for dev mode level 2) and
#                                targets/x64glibc (libhost.a, Scrt1.o, libunwind.a, the libc
#                                stubs); targets/dev/x64glibc: the same with the dev host
#                                (cargo feature `dev`: new markup with no build, D3)
#         bin/boink               the template compiler (zig/boink, static, x86_64 baseline)
#         bin/boink-build          builds an app as scripts/blitz.sh build does: boink for a
#                                directory with .boink templates, the `ops` flavor by what
#                                the app exposes; `keep` or `ops_keep` only with
#                                BOINK_DEV_KEEP=1
#                                (platforms/blitz/sdk/boink-build)
#         examples/blitz/      counter, todos (Tailwind), windows, todomvc_tpl (TodoMVC
#                                from a template); examples/widgets
#         LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md, licenses/ (made by
#                                scripts/blitz-licenses.py), README.md
#       No other .roc goes in: one there (spec.roc, a test's leftover) fails the packaging.
#       SKIP_BUILD=1 reuses the last build (`build`).
#   scripts/package-blitz.sh build [STEP...]
#       the builds sdk packs, each in its own capped scope (600 s), in this order: sources (the
#       patched Blitz sources), dev-host (the dist profile with the cargo feature `dev`),
#       host (the dist profile), crt (scripts/blitz.sh crt-files: the C runtime files), boink.
#       No STEP: all of them. When all of them do not fit one 600 s job (a cold target
#       directory), run the steps as separate jobs, then SKIP_BUILD=1 ... sdk (scripts/ci.sh
#       blitz-release-smoke does).
#   scripts/package-blitz.sh steps
#       the build steps, in order, one a line.
#   scripts/package-blitz.sh smoke [VERSION]
#       sdk (RELEASE_DIR default .tmp/blitz-release/web, which `tools/zig/zig build release
#       -Drelease-out=.tmp/blitz-release/web` makes; VERSION default: its manifest's), then the
#       release smoke test in a fresh directory with roc alone on PATH (PATH is a directory
#       holding roc only: no cargo, rustc, zig, cc or ld) and a fresh home and Roc cache. The
#       bundles the SDK names go into that cache from a server of RELEASE_DIR on 127.0.0.1,
#       as a download of their release URLs would (scripts/release-lib.sh; the URLs are not
#       uploaded yet), so the bytes built against are the release's; only roc-websocket (the
#       platform's `ws`, not Boink's) is copied from the user's cache when it is there
#       (release-lib.sh new_home). Then: unpack the archive, `roc build` counter, todos, windows
#       and widgets against it, run the counter's M0 script (tests/blitz/m0), a harness script of
#       todos on Blitz against the expected output, and one that opens the widgets' dialog
#       (roc-boink-html-widgets); bin/boink-build of todomvc_tpl (boink and the
#       `ops` flavor) and of its plain flavor (BOINK_FLAVOR=view), both run with the sets
#       script (tests/blitz/sets/todomvc.txt) under the debug check: the ops flavor calls
#       fewer holes; bin/boink-build of todos with BOINK_DEV_KEEP=1 (the `keep` flavor) and dev
#       mode's kept model (tests/blitz/dev/keep-save.txt, keep-load.txt), and without it (the
#       plain platform: "model not saved: no keep"); bin/boink of todomvc_tpl on the
#       `ops_dev` flavor (the dev host) swaps in new markup from a dev-specs file; check what the executables need at run
#       time (NEEDED: libc, libm, libpthread, libdl, librt only), that they carry no debug
#       info and no build-machine path; the windows example opens its three OS windows and
#       closes itself, on a hidden display (window-check). Prints the sizes. When no hidden
#       display can start, the window check is skipped, and a `[release-smoke] skip:` line and
#       the last line ("skipped (not passed): ...") say so and why; with RELEASE_GATE=1 that fails.
#   scripts/package-blitz.sh window-check EXE
#       the smoke's window check alone, on EXE (a build of examples/blitz/windows.roc):
#       scripts/hidden-display.sh runs it (Xvfb in a bwrap sandbox), with the caller's
#       DISPLAY, WAYLAND_DISPLAY and DBUS_SESSION_BUS_ADDRESS unset, so it never opens a window
#       on the caller's display. Exit 0 passed, 1 failed, 77 skipped (no hidden display: no
#       Xvfb, bwrap, dbus-run-session or lavapipe). Test: tests/release/smoke_window_test.sh.
#   scripts/package-blitz.sh sizes
#       the size of libhost.a (release and dist profiles) and of the counter linked with
#       each, unstripped and stripped (the numbers in blitz-design.md 12, M6).
#
# Needs: the repo's tools/zig/zig and tools/roc/roc, cargo (~/.cargo/bin), python3, tar,
# binutils (strip, readelf); for the window check, what scripts/hidden-display.sh needs (Xvfb,
# bwrap, dbus-run-session, lavapipe). Test-only: HIDDEN_DISPLAY=PATH runs the window check
# through PATH in place of scripts/hidden-display.sh (tests/release/smoke_window_test.sh gives
# a stand-in that exits 77, as the wrapper does without Xvfb). Every build runs in a capped
# scope (systemd-run, MemoryMax=16G, no swap, at most 600 s: CAP_TIMEOUT, which may only be
# lower); TMPDIR is .tmp/tmp.
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
export TMPDIR=$ROOT/.tmp/tmp
mkdir -p "$TMPDIR"
ROC=${ROC:-$ROOT/tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
# The local server, the fresh home and the priming of the smoke (release.sh's functions).
roc=$ROC
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh
CARGO=${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/.tmp/blitz/target}
PF=platforms/blitz
REL=$ROOT/.tmp/blitz-release
CAP_TIMEOUT=${CAP_TIMEOUT:-600}
HIDDEN_DISPLAY=${HIDDEN_DISPLAY:-$ROOT/scripts/hidden-display.sh}
case $CAP_TIMEOUT in '' | *[!0-9]*) echo "package-blitz: CAP_TIMEOUT=$CAP_TIMEOUT is not a number of seconds" >&2; exit 2 ;; esac
[ "$CAP_TIMEOUT" -le 600 ] || { echo "package-blitz: CAP_TIMEOUT=$CAP_TIMEOUT is over the 600 s one job may take; split the job (scripts/package-blitz.sh build STEP)" >&2; exit 2; }
cap() { systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout "$CAP_TIMEOUT" "$@"; }
# The C runtime files (scripts/blitz.sh crt_files makes them in the target directory).
CRT_FILES="Scrt1.o libunwind.a libc_nonshared.a libm.so.6 libpthread.so.0 libdl.so.2 librt.so.1 libld.so.2 libc.so.6"

# The builds of the SDK, one capped scope each (`build`). The hosts use the dist profile with
# source paths remapped, so no build-machine path is in them.
BUILD_STEPS="sources dev-host host crt boink"
dist_cargo() { # cargo build options...
	local remap="--remap-path-prefix=$ROOT=/boink --remap-path-prefix=$HOME/.cargo=/cargo --remap-path-prefix=$HOME/.rustup=/rustup"
	(cd "$PF/host" && CARGO_ENCODED_RUSTFLAGS=$(printf '%s' "$remap" | tr ' ' '\037') cap "$CARGO" build --profile dist -j6 "$@" >&2)
}
build_step() { # step
	case $1 in
	sources) cap env CARGO="$CARGO" scripts/blitz.sh sources >&2 ;;
	# The two hosts share target/dist: each is copied out as soon as it is built (the
	# dev host: the cargo feature `dev`, for ops_dev.roc and ops_keep_dev.roc). The plain one
	# last, so target/dist/libhost.a is the plain host after a whole build (`sizes`).
	dev-host | host)
		dist_cargo $([ "$1" = host ] || echo --features dev) || return 1
		mkdir -p "$REL/$1"
		cp "$CARGO_TARGET_DIR/dist/libhost.a" "$REL/$1/libhost.a"
		;;
	crt) cap scripts/blitz.sh crt-files >&2 ;;
	boink) boink_dist ;;
	*) echo "package-blitz: no build step $1 (steps: $BUILD_STEPS)" >&2; return 2 ;;
	esac
}
build() { # [step...]
	local s
	[ $# -gt 0 ] || set -- $BUILD_STEPS
	for s in "$@"; do
		echo "[package-blitz] build $s" >&2
		build_step "$s" || { echo "package-blitz: build step $s failed" >&2; return 1; }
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
		-femit-bin="$REL/boink/bin/boink" --cache-dir "$REL/boink-cache" --global-cache-dir "$ROOT/.tmp/blitz/zig-global-cache" >&2 \
		|| { echo "package-blitz: boink did not build" >&2; return 1; }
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

# release_urls RELEASE_DIR VERSION: `ALIAS URL` of each package the SDK names (core, html, ui),
# from RELEASE_DIR/manifest.json (scripts/release.sh). Fails, saying why, when the manifest is
# missing, not JSON, of another version, or lacks one of them, or when a bundle's file is not
# in RELEASE_DIR, its URL is not base_url/file, or its bytes are not the manifest's.
release_urls() {
	python3 -I - "$1" "$2" << 'PY'
import hashlib, json, os, re, sys
rel, version = sys.argv[1:]
path = os.path.join(rel, "manifest.json")
def die(why):
    sys.exit(f"package-blitz: {path}: {why}")
try:
    with open(path) as f:
        m = json.load(f)
except FileNotFoundError:
    sys.exit(f"package-blitz: no release manifest {path}: the SDK names the release's packages by URL; run scripts/release.sh {version} (zig build release) and give its out_dir as RELEASE_DIR")
except ValueError as e:
    die(f"not JSON ({e})")
if not isinstance(m, dict) or not isinstance(m.get("files"), list):
    die("not a manifest of scripts/release.sh (no files list)")
if m.get("version") != version:
    die(f"the release {m.get('version')!r}, not {version!r}")
base = str(m.get("base_url", "")).rstrip("/")
if not re.fullmatch(r'https?://[^\s"]+', base):
    die(f"base_url {base!r} is not an http(s) URL")
files = {f.get("name"): f for f in m["files"] if isinstance(f, dict)}
for name, alias in (("roc-boink-core", "core"), ("roc-boink-html", "html"), ("roc-boink-html-widgets", "ui")):
    f = files.get(name)
    if f is None:
        die(f"names no {name}")
    file, h, url = f.get("file", ""), f.get("hash", ""), f.get("url", "")
    if not re.fullmatch(r"[A-Za-z0-9]+", h) or file != f"{name}-{h}.tar.zst":
        die(f"{name}: the file {file!r} is not {name}-<hash>.tar.zst with the hash {h!r}")
    if url != f"{base}/{file}":
        die(f"{name}: the URL {url!r} is not {base}/{file}")
    try:
        with open(os.path.join(rel, file), "rb") as b:
            data = b.read()
    except OSError as e:
        die(f"{name}: {file} is not in {rel} ({e.strerror})")
    if hashlib.sha256(data).hexdigest() != f.get("sha256") or len(data) != f.get("bytes"):
        die(f"{name}: {file} is not the manifest's (sha256 or bytes differ)")
    print(alias, url, file)
PY
}

# url_headers DIR ALIAS URL...: in every app or platform header under DIR, a package named by
# a relative path into packages/ (`core: "../../packages/core/main.roc"`) is named by its URL.
url_headers() {
	python3 -I - "$@" << 'PY'
import os, re, sys
top, pairs = sys.argv[1], sys.argv[2:]
urls = dict(zip(pairs[::2], pairs[1::2]))
for d, _, names in os.walk(top):
    for n in names:
        if not n.endswith(".roc"):
            continue
        p = os.path.join(d, n)
        s = open(p).read()
        def url(m):
            if m.group(2) not in urls:
                sys.exit(f"package-blitz: {p}: no release URL for the package {m.group(2)}")
            return f'{m.group(1)}"{urls[m.group(2)]}"'
        t = re.sub(r'^(\s*[a-z_]+: )"(?:\.\./)+packages/([a-z]+)/main\.roc"', url, s, flags=re.M)
        if t != s:
            open(p, "w").write(t)
PY
}

# check_headers DIR CORE_URL: the one-core rule in the stage. No header names a package by a
# path (only the platform, `pf: platform "..."`, is a path: the SDK is a directory), and every
# app or platform header names core by CORE_URL.
check_headers() {
	local top=$1 core_url=$2 f bad=0
	while IFS= read -r f; do
		if grep -nE '^[^#]*: "\.{1,2}/' "$f" >&2; then
			echo "package-blitz: $f names a package by a path (the SDK has no packages; a second core)" >&2
			bad=1
		fi
		if grep -qE '^(app \[|platform ")' "$f" && ! grep -qF "core: \"$core_url\"," "$f"; then
			echo "package-blitz: $f does not name core by $core_url" >&2
			bad=1
		fi
	done < <(find "$top" -name '*.roc' | LC_ALL=C sort)
	[ $bad -eq 0 ]
}

sdk() {
	local version=${1:-0.0.1} out=${2:-dist/blitz-${1:-0.0.1}}
	local name="roc-boink-blitz-$version-x86_64-linux"
	local stage="$REL/$name"
	local release=${RELEASE_DIR:-dist/$version} urls core_url html_url ui_url
	# The URLs first: a missing or wrong manifest fails before any build.
	urls=$(release_urls "$release" "$version") || exit 1
	core_url=$(awk '$1 == "core" { print $2 }' <<< "$urls")
	html_url=$(awk '$1 == "html" { print $2 }' <<< "$urls")
	ui_url=$(awk '$1 == "ui" { print $2 }' <<< "$urls")
	[ -n "${SKIP_BUILD:-}" ] || build || exit 1
	[ -f "$REL/host/libhost.a" ] || { echo "package-blitz: no dist build of the host ($REL/host/libhost.a)" >&2; exit 1; }
	[ -f "$REL/dev-host/libhost.a" ] || { echo "package-blitz: no dist build of the dev host ($REL/dev-host/libhost.a)" >&2; exit 1; }
	[ -x "$REL/boink/bin/boink" ] || boink_dist || exit 1
	rm -rf "$stage"
	mkdir -p "$stage/$PF/targets/x64glibc" "$stage/$PF/targets/dev/x64glibc" "$stage/examples/blitz/todomvc_tpl" "$stage/examples/widgets" "$stage/bin"
	# The platform's .roc files, exactly: its tracked modules and the release flavors
	# (gitignored; made from main.roc by `boink flavor`, the SDK's boink). The flavors are
	# the rows of `boink flavor --list --platform=blitz` with axes but no test-only axis
	# (nosets); test files left in $PF (spec.roc, spec_ops.roc, edits_mutant.roc) stay out.
	local boink=$REL/boink/bin/boink mods flavors f axes
	mods=$(git ls-files -- ":(glob)$PF/*.roc")
	[ -n "$mods" ] || { echo "package-blitz: no tracked $PF/*.roc (git ls-files)" >&2; exit 1; }
	flavors=$("$boink" flavor --list --platform=blitz | while read -r f axes; do
		case " $axes " in "  ") ;; *" nosets "*) ;; *) echo "$PF/$f" ;; esac
	done)
	[ -n "$flavors" ] || { echo "package-blitz: no flavor in boink flavor --list --platform=blitz" >&2; exit 1; }
	BOINK=$boink scripts/blitz.sh flavors > /dev/null
	for f in $mods $flavors; do cp "$f" "$stage/$PF/"; done
	# Nothing else: every .roc of the stage's platform is one of those.
	local want got
	want=$(for f in $mods $flavors; do echo "${f#$PF/}"; done | sort)
	got=$(cd "$stage/$PF" && find . -name '*.roc' | sed 's#^\./##' | sort)
	if [ "$got" != "$want" ]; then
		echo "package-blitz: the stage's $PF has .roc files that are not the platform's modules and release flavors:" >&2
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
	cp examples/blitz/counter.roc examples/blitz/todos.roc examples/blitz/todos.css examples/blitz/tw.css examples/blitz/windows.roc "$stage/examples/blitz/"
	cp examples/blitz/todomvc_tpl/app.roc examples/blitz/todomvc_tpl/TodoMvc.boink "$stage/examples/blitz/todomvc_tpl/"
	cp examples/widgets/Widgets.roc examples/widgets/blitz.roc "$stage/examples/widgets/"
	# The packages by their release URLs (one-core rule): the platform, its flavors and the
	# examples. The platform stays a path: the SDK is a directory platform.
	url_headers "$stage" core "$core_url" html "$html_url" ui "$ui_url" || exit 1
	check_headers "$stage" "$core_url" || exit 1
	[ ! -e "$stage/packages" ] || { echo "package-blitz: the stage has packages/ (the packages are the release's URL bundles)" >&2; exit 1; }
	# LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md and licenses/.
	CARGO=$CARGO python3 -I scripts/blitz-licenses.py "$stage" || { echo "package-blitz: the license files are not complete" >&2; exit 1; }
	cat > "$stage/README.md" <<EOF
# Boink Blitz $version (x86_64 Linux, glibc 2.31 or newer)

Roc apps with \`roc-boink-html\` views, rendered by Blitz (Stylo, Taffy, Parley, Vello on
wgpu), several windows, accessibility over AT-SPI, and IO on threads (HTTP(S),
WebSockets, files, processes). You need \`roc\` only
($(grep -o 'nightly-[0-9a-z-]*' $PF/main.roc | head -1)); the host is prebuilt.

The SDK holds the platform, not the packages: \`core\`, \`html\` and \`ui\` are the Boink
$version release's bundles, named by their URLs. The first build of an app needs the
network: \`roc\` downloads the bundles (and the platform's \`roc-websocket\`) into its
cache, which serves them from then on.

    cd examples/blitz
    roc build counter.roc && ./counter
    roc build windows.roc && ./windows prefs bare      # three windows
    cd ../widgets && roc build blitz.roc && ./blitz
    cd ../blitz/todomvc_tpl && ../../../bin/boink-build app.roc && ./app   # a template app

Template apps (\`.boink\` files next to the app, docs: the Boink repository's
docs/TEMPLATES_DESIGN.md) are built with \`bin/boink-build APP.roc [roc build options]\`: it runs
\`bin/boink\` (the template compiler, prebuilt) and, for an app that exposes \`ops\`, the
\`ops\` flavor of the platform (\`platforms/blitz/ops.roc\`: the op list with the
templates' read and write sets, so an update calls only the holes that read what it
wrote). With \`BOINK_DEV_KEEP=1\`, an app that exposes \`keep\` (\`examples/blitz/todos.roc\`)
gets the \`keep\` flavor (\`keep.roc\`; \`ops_keep.roc\` with \`ops\` too): in dev mode its model
is saved with \`keep.save\` when the app is ended for a rebuild and loaded with \`keep.load\`
after \`init!\` in the next build. Without it the plain platform ignores \`keep\`.
\`BOINK_FLAVOR=view bin/boink-build ...\` builds the plain flavor. \`ops_dev.roc\` and
\`ops_keep_dev.roc\` are the \`ops\` flavors on the dev host (\`targets/dev/\`): an app built
on them takes new markup from a \`dev-specs\` file with no build (dev mode level 2). An app without
templates, \`ops\` or \`keep\` is built by \`roc build\` as usual.

An app's header (the platform by its path in this SDK, relative to the app):

    app [Model, init!, view] {
        core: "$core_url",
        html: "$html_url",
        pf: platform "<sdk>/platforms/blitz/main.roc",
    }

With the components (\`roc-boink-html-widgets\`), add

        ui: "$ui_url",

Name core by exactly this URL: the platform names it so, and two spellings of core are two
packages.

Executables need libc, libm, libpthread, libdl and librt at run time; Wayland or X11,
Vulkan or OpenGL, fontconfig and AT-SPI are used when present. \`roc build\` keeps
symbols: \`strip\` an executable before shipping it. The host's options:
\`--boink-size WxH\`, \`--boink-check\` (render law and convention checks), \`--boink-run\` (no
window: command-line tools), \`--boink-ui FILE\` (the headless test harness). Licenses: LICENSE
(Boink), THIRD_PARTY_LICENSES.md (the code inside an executable), THIRD_PARTY_NOTICES.md
and licenses/.
EOF
	mkdir -p "$out"
	out=$(cd "$out" && pwd)
	tar -C "$REL" -czf "$out/$name.tar.gz" "$name"
	echo "[package-blitz] $out/$name.tar.gz ($(du -h "$out/$name.tar.gz" | cut -f1)); libhost.a $(du -h "$stage/$PF/targets/x64glibc/libhost.a" | cut -f1)" >&2
	printf '%s\n' "$out/$name.tar.gz"
}

smoke() {
	local release=${RELEASE_DIR:-$REL/web}
	local version=${1:-}
	if [ -z "$version" ]; then
		version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$release/manifest.json") \
			|| { echo "package-blitz: smoke: no version from $release/manifest.json (tools/zig/zig build release -Drelease-out=$release makes the release)" >&2; exit 1; }
	fi
	local archive urls
	urls=$(release_urls "$release" "$version") || exit 1
	archive=$(RELEASE_DIR=$release sdk "$version" "$REL/dist")
	local dir=$REL/smoke.$$
	rm -rf "$dir"
	mkdir -p "$dir/bin"
	serve_pid=
	# The server is stopped on every way out (a failed build exits under set -e).
	# shellcheck disable=SC2064
	trap "[ -z \"\$serve_pid\" ] || { kill \"\$serve_pid\" && wait \"\$serve_pid\"; } 2> /dev/null || true$([ -n "${KEEP:-}" ] || echo "; rm -rf '$dir'")" EXIT
	tar -C "$dir" -xzf "$archive"
	local top="$dir/roc-boink-blitz-$version-x86_64-linux"
	local fails=0
	bad() { echo "[release-smoke] FAIL: $*"; fails=$((fails + 1)); }
	# roc alone: PATH has roc and nothing else (no cargo, rustc, zig, cc or ld).
	ln -s "$ROC" "$dir/bin/roc"
	local path="$dir/bin"
	# A fresh home and Roc cache, and in it the bundles the SDK names, from a server of the
	# release on 127.0.0.1: a download of their release URLs (not uploaded yet) gives these
	# bytes, which Roc checks against the hash in the URL. Nothing of Boink comes from elsewhere.
	local home=$dir/home f
	new_home "$home"
	serve_dir "$(cd "$release" && pwd)" "$dir"
	for f in $(awk '{ print $3 }' <<< "$urls"); do
		fetch "$home" "$dir" "$f" package || { echo "package-blitz: smoke: cannot prime $f" >&2; exit 1; }
	done
	echo "[release-smoke] a fresh Roc cache ($home/.cache/roc/packages) with $(awk '{ printf "%s%s", sep, $3; sep = ", " }' <<< "$urls") from 127.0.0.1:$serve_port"
	local app exe
	for app in examples/blitz/counter examples/blitz/todos examples/blitz/windows examples/widgets/blitz; do
		exe=$top/$app
		if (cd "$(dirname "$exe")" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" roc build $ROC_LOWER --opt=speed "$(basename "$app").roc" > "$dir/$(basename "$app").build" 2>&1) && [ -x "$exe" ]; then
			echo "[release-smoke] roc build $app.roc: $(du -h "$exe" | cut -f1) ($(strip -o "$exe.stripped" "$exe" && du -h "$exe.stripped" | cut -f1) stripped)"
		else
			bad "roc build $app.roc"
			tail -15 "$dir/$(basename "$app").build"
		fi
	done
	exe=$top/examples/blitz/counter
	if [ -x "$exe" ]; then
		local got=$dir/counter.out
		if (cd / && timeout 60 "$exe" --boink-check --boink-script "$ROOT/tests/blitz/m0/counter.txt" > "$got" 2> "$got.err") && diff -u tests/blitz/m0/counter.expected "$got" > /dev/null; then
			echo "[release-smoke] counter: the M0 script's output equals tests/blitz/m0/counter.expected"
		else
			bad "counter: the M0 script"
			diff -u tests/blitz/m0/counter.expected "$got" | head -20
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
	exe=$top/examples/blitz/todos
	if [ -x "$exe" ]; then
		local got=$dir/todos.out
		# (From the checkout: the script writes its screenshots to .tmp/screens.)
		if (cd "$ROOT" && timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/m2/todos.txt" > "$got" 2> "$got.err") && diff -u tests/blitz/m2/todos.expected "$got" > /dev/null; then
			echo "[release-smoke] todos: the harness script tests/blitz/m2/todos.txt on Blitz passes"
		else
			bad "todos: tests/blitz/m2/todos.txt"
			diff -u tests/blitz/m2/todos.expected "$got" | head -20
			tail -5 "$got.err"
		fi
	fi
	# The components (roc-boink-html-widgets by its URL): the dialog opens.
	exe=$top/examples/widgets/blitz
	if [ -x "$exe" ]; then
		local got=$dir/widgets.out
		printf '%s\n' 'size 640 720' 'expect count "#dlg" 0' 'click #open-dialog' 'expect count "#dlg" 1' 'expect text #dlg-title "Rename"' > "$dir/widgets.txt"
		if (cd "$ROOT" && timeout 120 "$exe" --boink-check --boink-ui "$dir/widgets.txt" > "$got" 2> "$got.err"); then
			echo "[release-smoke] widgets: the dialog of examples/widgets/blitz.roc opens on Blitz"
		else
			bad "widgets: $dir/widgets.txt"
			grep -A3 FAIL "$got" | head -12
			tail -5 "$got.err"
		fi
	fi
	# Dev mode level 3 with the SDK: bin/boink-build with BOINK_DEV_KEEP=1 gives todos (it
	# exposes `keep`) the keep flavor; its model goes through roc_keep_save to a model file and
	# back through roc_keep_load in the next run (the harness scripts of scripts/blitz.sh dev).
	exe=$top/examples/blitz/todos-keep
	if (cd "$top/examples/blitz" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" BOINK_DEV_KEEP=1 "$top/bin/boink-build" todos.roc --output="$exe" > "$dir/todos-keep.build" 2>&1) && [ -x "$exe" ]; then
		local st=$dir/keep/dev-state code=0
		(cd "$ROOT" && BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/dev/keep-save.txt" > "$dir/keep-save.out" 2> "$dir/keep-save.err") || code=$?
		[ $code -eq 0 ] && (cd "$ROOT" && BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/dev/keep-load.txt" > "$dir/keep-load.out" 2> "$dir/keep-load.err") || code=$?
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
	exe=$top/examples/blitz/todos-plain
	if (cd "$top/examples/blitz" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" "$top/bin/boink-build" todos.roc --output="$exe" > "$dir/todos-plain.build" 2>&1) && [ -x "$exe" ]; then
		local stp=$dir/plain/dev-state code=0
		(cd "$ROOT" && BOINK_DEV_STATE="$stp" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/dev/keep-save.txt" > "$dir/plain-save.out" 2> "$dir/plain-save.err") || code=$?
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
	# A template app with the ops flavor (bin/boink-build: bin/boink and platforms/blitz/ops.roc),
	# then its plain flavor; both run the sets script under the debug check. The ops flavor
	# skips the holes its read sets rule out, so it calls fewer.
	local tdir=$top/examples/blitz/todomvc_tpl f calls_ops= calls_view=
	for f in ops view; do
		exe=$tdir/app-$f
		if (cd "$tdir" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" BOINK_FLAVOR=$f "$top/bin/boink-build" app.roc --output="$exe" > "$dir/todomvc_tpl-$f.build" 2>&1) && [ -x "$exe" ]; then
			echo "[release-smoke] bin/boink-build examples/blitz/todomvc_tpl/app.roc ($f flavor): $(du -h "$exe" | cut -f1)"
		else
			bad "bin/boink-build todomvc_tpl ($f flavor)"
			tail -15 "$dir/todomvc_tpl-$f.build"
			continue
		fi
		local got=$dir/todomvc_tpl-$f.out code=0
		(cd "$ROOT" && cap env BOINK_ALLOC_TAG=$f BOINK_UI_TRACE="$dir/todomvc_tpl-$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/sets/todomvc.txt" > "$got" 2> "$got.err") || code=$?
		if [ $code -ne 0 ]; then
			bad "todomvc_tpl ($f flavor): tests/blitz/sets/todomvc.txt (exit $code)"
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
	# made by tests/blitz/dev/specs.zig with boink's encoder) is swapped in with no build.
	exe=$tdir/app-dev
	if (cd "$tdir" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" "$top/bin/boink" build --roc=roc --replace-dep "$top/$PF/main.roc" "$top/$PF/ops_dev.roc" --output="$exe" app.roc > "$dir/todomvc_tpl-dev.build" 2>&1) && [ -x "$exe" ]; then
		local sd=$dir/dev-specs tool=$REL/specs-tool
		mkdir -p "$sd/state"
		sed 's#<h1>todos</h1>#<h1>my todos</h1>#' "$tdir/TodoMvc.boink" > "$sd/TodoMvc.boink"
		printf '%s\n' 'args "0"' 'expect count ".todo-list li" 0' 'until 20000 expect text h1 "my todos"' 'type .new-todo "milk"' 'key Enter' 'expect count ".todo-list li" 1' > "$sd/specs.txt"
		code=0
		cap "$ROOT/tools/zig/zig" build-exe -OReleaseSafe --dep markup -Mroot=tests/blitz/dev/specs.zig --dep core_boink --dep html_boink --dep dvui_boink --dep macos_boink -Mmarkup=zig/boink/src/markup.zig \
			-Mcore_boink=packages/core/boink.zon -Mhtml_boink=packages/html/boink.zon -Mdvui_boink=packages/dvui/boink.zon -Mmacos_boink=packages/macos/boink.zon -femit-bin="$tool" \
			--cache-dir "$REL/zig-cache" --global-cache-dir "$ROOT/.tmp/blitz/zig-global-cache" > "$sd/tool.log" 2>&1 \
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
	local skipped= window_skip=
	exe=$top/examples/blitz/windows
	if [ -x "$exe" ]; then
		code=0
		window_check "$exe" "$dir" || code=$?
		case $code in
		0) ;;
		77) skipped="windows in a window: $window_skip" ;;
		*) fails=$((fails + 1)) ;;
		esac
	fi
	if [ $fails -ne 0 ]; then
		echo "[release-smoke] $fails failure(s)"
		return 1
	fi
	echo "[release-smoke] all passed: $(basename "$archive") ($(du -h "$archive" | cut -f1)) builds and runs its examples with roc alone${skipped:+; skipped (not passed): $skipped}"
}

# The windows example's three OS windows (`window-check`, and the last part of `smoke`), on a
# hidden display, never on the caller's: scripts/hidden-display.sh (Xvfb in a bwrap sandbox with
# a private /tmp, runtime directory, network and D-Bus session), with the caller's DISPLAY,
# WAYLAND_DISPLAY and DBUS_SESSION_BUS_ADDRESS unset and HOME and XDG_* private (DIR/windows.home).
# Without a hidden display (the wrapper's exit 77: no Xvfb, bwrap, dbus-run-session or
# lavapipe) the check does not run, and says so: a `[release-smoke] skip:` line with the
# wrapper's reason (also in the caller's window_skip); with RELEASE_GATE=1 that is a failure.
window_check() { # exe dir -> 0 passed, 1 failed, 77 skipped
	local exe=$1 dir=$2 log=$2/windows.log h=$2/windows.home code=0 why
	mkdir -p "$h/.config" "$h/.local/share" "$h/.local/state" "$h/.cache"
	(cd / && env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS "$HIDDEN_DISPLAY" --timeout 60 -- \
		env HOME="$h" XDG_CONFIG_HOME="$h/.config" XDG_DATA_HOME="$h/.local/share" XDG_STATE_HOME="$h/.local/state" XDG_CACHE_HOME="$h/.cache" \
		"$exe" prefs bare --boink-check --boink-exit-after 1000 > "$log" 2>&1) || code=$?
	if [ $code -eq 77 ] && why=$(grep -m1 -o 'hidden-display: skip: .*' "$log"); then
		why="no hidden display (${why#hidden-display: skip: })"
		if [ "${RELEASE_GATE:-}" = 1 ]; then
			echo "[release-smoke] FAIL: windows in a window: $why (RELEASE_GATE=1)"
			return 1
		fi
		window_skip=$why
		echo "[release-smoke] skip: windows in a window: $why"
		return 77
	fi
	if [ $code -eq 0 ] && grep -q 'window 2: "Bare"' "$log"; then
		echo "[release-smoke] windows: three OS windows opened, idle, closed on a hidden display ($(grep -o 'Xvfb :[0-9]*' "$log" | head -1); $(grep -o 'first frame at [0-9]* ms' "$log"))"
		return 0
	fi
	echo "[release-smoke] FAIL: windows in a window (exit $code)"
	tail -8 "$log"
	return 1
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
window-check)
	[ $# -eq 1 ] && [ -x "$1" ] || { echo "package-blitz: window-check EXE: EXE is a build of examples/blitz/windows.roc" >&2; exit 2; }
	exe=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
	rm -rf "$REL/window-check"
	mkdir -p "$REL/window-check"
	window_check "$exe" "$REL/window-check"
	;;
sizes) sizes ;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
