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
#       bundles, and every header of the SDK (the platform, the examples)
#       names each package it uses by its release URL, the one spelling of core in a
#       release (one-core rule, scripts/release.sh). The URLs come from the manifest.json
#       of scripts/release.sh in RELEASE_DIR (default dist/VERSION, release.sh's out_dir):
#       no manifest, a manifest of another version, a bundle missing from it or from
#       RELEASE_DIR, or one whose bytes are not the manifest's fails the packing, and so does
#       a header of the stage with a path to a package. The first build of an SDK app
#       downloads the bundles (the network); then Roc's cache serves them by hash.
#         platforms/blitz/       the platform: its Roc modules (the tracked platforms/blitz/*.roc,
#                                one main.roc for every app) and targets/x64glibc (libhost.a,
#                                Scrt1.o, libunwind.a, the libc stubs). The one host has dev
#                                mode, linked only into an app whose `main` has `dev`
#                                (`boink dev`, BOINK_DEV=1 bin/boink-build)
#         bin/boink               the template compiler (zig/boink, static, x86_64 baseline)
#         bin/boink-build          builds an app as scripts/blitz.sh build does: boink for a
#                                directory with .boink templates, else roc; BOINK_DEV=1: the
#                                dev build (platforms/blitz/sdk/boink-build)
#         examples/blitz/      counter, todos (Tailwind), windows, todomvc_tpl (TodoMVC
#                                from a template); examples/widgets
#         LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md, licenses/ (made by
#                                scripts/blitz-licenses.py), README.md
#       No other .roc goes in: one there (spec.roc, a test's leftover) fails the packaging.
#       SKIP_BUILD=1 reuses the last build (`build`).
#   scripts/package-blitz.sh build [STEP...]
#       the builds sdk packs, each in its own capped scope (600 s), in this order: sources (the
#       patched Blitz sources), host-deps (every dependency of the host, dist profile:
#       scripts/cargo-deps.sh, so no cold build of the host is one job), host (the dist
#       profile), crt (scripts/blitz.sh crt-files: the C runtime files), boink.
#       No STEP: all of them. When all of them do not fit one 600 s job (a cold target
#       directory), run the steps as separate jobs, then SKIP_BUILD=1 ... sdk (scripts/ci.sh
#       blitz-release-smoke does).
#       The hosts of the platform bundle's other targets (scripts/release-platforms.sh, REL3
#       R1) are steps too, not in the default list: cross-deps:TRIPLE and cross:TRIPLE
#       (scripts/blitz.sh cross-deps and cross-host with the dist profile and the remapped
#       paths, into .tmp/blitz-release/host-ROC_TARGET/libhost.a) and crt:ROC_TARGET
#       (scripts/blitz.sh crt-files ROC_TARGET), for aarch64-unknown-linux-gnu (arm64glibc)
#       and x86_64-pc-windows-gnullvm (x64mingw).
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
#       (roc-boink-html-widgets); bin/boink-build of todomvc_tpl (boink, its `ops`) and of a
#       copy without `ops`, both run with the sets script (tests/blitz/sets/todomvc.txt) under
#       the debug check: with `ops` it calls fewer holes; the dev build of todos (BOINK_DEV=1)
#       and dev mode's kept model (tests/blitz/dev/keep-save.txt, keep-load.txt), and its
#       production build ("model not saved: no keep"); the dev build of todomvc_tpl swaps in
#       new markup from a dev-specs file; the size-and-symbol test (`dev_free`: production
#       counter, todos and todomvc_tpl have no dev mode, are not over the sizes of
#       tests/blitz/release-sizes.txt, and todos is the size of todos without `keep`); check
#       what the executables need at run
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
#   scripts/package-blitz.sh strip-archive LIB...
#       strip the debug info of each member of each archive, in place, by the member's format:
#       x86_64 ELF with binutils' strip, AArch64 ELF and x86_64 COFF with rustup's llvm-strip
#       (a COFF archive packed again with llvm-ar); a short import member (of a Windows import
#       library) has none and is kept. A member of another format fails it.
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
# host-deps: every dependency of the host with the same options (scripts/cargo-deps.sh), so a
# cold build is two jobs (CI7: 102 s, then 143 s for the host crate's fat LTO; 263 s in one).
BUILD_STEPS="sources host-deps host crt boink"
DIST_RUSTFLAGS=$(printf '%s' "--remap-path-prefix=$ROOT=/boink --remap-path-prefix=$HOME/.cargo=/cargo --remap-path-prefix=$HOME/.rustup=/rustup" | tr ' ' '\037')
dist_cargo() { # [--deps] cargo build options...
	local deps=()
	[ "${1:-}" != --deps ] || { deps=("$ROOT/scripts/cargo-deps.sh"); shift; }
	(cd "$PF/host" && CARGO_ENCODED_RUSTFLAGS=$DIST_RUSTFLAGS cap ${deps[@]+"${deps[@]}"} "$CARGO" build --profile dist -j6 "$@" >&2)
}
# The dist host of a cross target: scripts/blitz.sh cross-deps or cross-host (Zig as C compiler
# and linker) with the dist profile and dist_cargo's remapped paths.
dist_cross() { # cross-deps|cross-host TRIPLE
	CARGO_ENCODED_RUSTFLAGS=$DIST_RUSTFLAGS CROSS_PROFILE=dist cap env CARGO="$CARGO" scripts/blitz.sh "$1" "$2" >&2
}
cross_target_of() { # rust target -> the Roc target of a release host
	case $1 in
	aarch64-unknown-linux-gnu) echo arm64glibc ;;
	x86_64-pc-windows-gnullvm) echo x64mingw ;;
	*) echo "package-blitz: no release host for $1 (aarch64-unknown-linux-gnu, x86_64-pc-windows-gnullvm)" >&2; return 2 ;;
	esac
}
build_step() { # step
	case $1 in
	sources) cap env CARGO="$CARGO" scripts/blitz.sh sources >&2 ;;
	host-deps) dist_cargo --deps ;;
	host)
		dist_cargo || return 1
		mkdir -p "$REL/$1"
		cp "$CARGO_TARGET_DIR/dist/libhost.a" "$REL/$1/libhost.a"
		;;
	crt) cap scripts/blitz.sh crt-files >&2 ;;
	boink) boink_dist ;;
	cross-deps:*) cross_target_of "${1#*:}" > /dev/null && dist_cross cross-deps "${1#*:}" ;;
	cross:*)
		local t=${1#*:} rt
		rt=$(cross_target_of "$t") && dist_cross cross-host "$t" || return 1
		mkdir -p "$REL/host-$rt"
		cp "$ROOT/.tmp/blitz/cross-target/$t/dist/libhost.a" "$REL/host-$rt/libhost.a"
		;;
	crt:*) cap scripts/blitz.sh crt-files "${1#*:}" >&2 ;;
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
# stripped. Built by zig/boink/build.zig (its module list, BK1) into $REL/boink/bin/boink with
# its own cache.
boink_dist() {
	rm -rf "$REL/boink"
	cap env ZIG_GLOBAL_CACHE_DIR="$ROOT/.tmp/blitz/zig-global-cache" "$ROOT/tools/zig/zig" build --build-file "$ROOT/zig/boink/build.zig" -Dversion="$("$ROOT/scripts/zon-version.sh")" \
		-Dtarget=x86_64-linux -Dcpu=baseline -Dstrip --prefix "$REL/boink" --cache-dir "$REL/boink-cache" >&2 \
		|| { echo "package-blitz: boink did not build" >&2; return 1; }
	strip "$REL/boink/bin/boink"
}

# Strip the debug info of every member of an archive (Zig's and std's objects carry it), one
# member at a time by its format: x86_64 ELF with binutils' strip; AArch64 ELF and COFF (the
# MinGW host: objects and the big-object COFF of its LTO code) with rustup's llvm-strip, which
# refuses the MinGW archive as a whole (FL1b 5.2) but reads each member. A short import member
# (of a Windows import library) has no debug info and is kept byte for byte. A COFF archive is
# packed again with llvm-ar: binutils' ar rewrites short import members (lld-link then fails
# with "unknown file type"), and binutils' strip makes COFF objects larger.
LLVM_BIN=$(ls -d "$(rustc --print sysroot 2> /dev/null)"/lib/rustlib/*/bin 2> /dev/null | head -1)
LLVM_STRIP=$LLVM_BIN/llvm-strip
strip_archive() { # lib.a
	local lib=$1 work=$REL/strip kind m
	rm -rf "$work"
	mkdir -p "$work"
	python3 -I - "$lib" "$work" > "$work.kinds" <<'PY' || { rm -rf "$work" "$work.kinds"; return 1; }
import os, struct, sys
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
    member = "%05d_%s" % (n, name)
    open(os.path.join(out, member), "wb").write(body)
    if body[:4] == b"\x7fELF":
        kind = {62: "elf-x86_64", 183: "elf-aarch64"}.get(struct.unpack_from("<H", body, 18)[0], "elf-other")
    elif body[:4] == b"\0\0\xff\xff":
        # Version 0: a short import member; 2 or more: an anonymous (big-object) COFF.
        kind = "import" if struct.unpack_from("<H", body, 4)[0] == 0 else "coff-x86_64"
    elif body[:2] == b"\x64\x86":
        kind = "coff-x86_64"
    else:
        kind = "other"
    print(kind, member)
PY
	while read -r kind m; do
		case $kind in
		elf-x86_64) strip --strip-debug "$work/$m" ;;
		elf-aarch64 | coff-x86_64)
			[ -x "$LLVM_STRIP" ] || { echo "package-blitz: no llvm-strip for $m (rustup component add llvm-tools)" >&2; false; } \
				&& "$LLVM_STRIP" --strip-debug "$work/$m"
			;;
		import) ;;
		*) echo "package-blitz: $lib: the member $m is $kind, which no strip here reads" >&2; false ;;
		esac || { rm -rf "$work" "$work.kinds"; return 1; }
	done < "$work.kinds"
	local arc=ar
	! grep -q '^coff-' "$work.kinds" || arc=$LLVM_BIN/llvm-ar
	rm -f "$lib" "$work.kinds"
	(cd "$work" && "$arc" rcs "$lib" ./*)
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
	local version=${1:-$(scripts/zon-version.sh)} out=${2:-dist/blitz-${1:-$(scripts/zon-version.sh)}}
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
	[ -x "$REL/boink/bin/boink" ] || boink_dist || exit 1
	rm -rf "$stage"
	mkdir -p "$stage/$PF/targets/x64glibc" "$stage/examples/blitz/todomvc_tpl" "$stage/examples/widgets" "$stage/bin"
	# The platform's .roc files, exactly: its tracked modules (one main.roc for every app);
	# test files left in $PF (spec.roc, edits_mutant.roc) stay out.
	local mods f
	mods=$(git ls-files -- ":(glob)$PF/*.roc")
	[ -n "$mods" ] || { echo "package-blitz: no tracked $PF/*.roc (git ls-files)" >&2; exit 1; }
	for f in $mods; do cp "$f" "$stage/$PF/"; done
	# Nothing else: every .roc of the stage's platform is one of those.
	local want got
	want=$(for f in $mods; do echo "${f#$PF/}"; done | sort)
	got=$(cd "$stage/$PF" && find . -name '*.roc' | sed 's#^\./##' | sort)
	if [ "$got" != "$want" ]; then
		echo "package-blitz: the stage's $PF has .roc files that are not the platform's modules:" >&2
		diff <(echo "$want") <(echo "$got") >&2 || true
		exit 1
	fi
	cp "$REL/boink/bin/boink" "$PF/sdk/boink-build" "$stage/bin/"
	cp "$REL/host/libhost.a" "$stage/$PF/targets/x64glibc/libhost.a"
	chmod u+w "$stage/$PF/targets/x64glibc/libhost.a"
	strip_archive "$stage/$PF/targets/x64glibc/libhost.a"
	for f in $CRT_FILES; do
		cp "$PF/targets/x64glibc/$f" "$stage/$PF/targets/x64glibc/"
	done
	cp examples/blitz/counter.roc examples/blitz/todos.roc examples/blitz/todos.css examples/blitz/tw.css examples/blitz/windows.roc "$stage/examples/blitz/"
	cp examples/blitz/todomvc_tpl/app.roc examples/blitz/todomvc_tpl/TodoMvc.boink "$stage/examples/blitz/todomvc_tpl/"
	cp examples/widgets/Widgets.roc examples/widgets/blitz.roc "$stage/examples/widgets/"
	# The packages by their release URLs (one-core rule): the platform and the examples. The platform stays a path: the SDK is a directory platform.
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
\`bin/boink\` (the template compiler, prebuilt). An app is one value, \`main = App.{ init!, view }\`;
a template app adds \`ops\` (the op list with the templates' read and write sets, so an update
calls only the holes that read what it wrote), and \`keep\` saves the model over a rebuild in
dev mode (\`examples/blitz/todos.roc\`). The platform reads only the fields the app gives.
\`BOINK_DEV=1 bin/boink-build ...\` makes the dev build: \`dev: {}\` (and a \`keep\` when the app
gives none) goes into the \`App.{ ... }\` of boink's copy of the app, which links the host's dev
mode (a kept model, the error overlay, new markup from a \`dev-specs\` file with no build). A
production build carries no dev mode and no \`keep\`. An app without templates is built by
\`roc build\` as usual.

An app's header (the platform by its path in this SDK, relative to the app):

    app [Model, main] {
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
	# Dev mode level 3 with the SDK: BOINK_DEV=1 bin/boink-build makes the dev build of todos
	# (`dev: {}` in the copy's `App.{ ... }`, so the platform reads its `keep`); its model goes
	# through roc_keep_save to a model file and back through roc_keep_load in the next run
	# (the harness scripts of scripts/blitz.sh dev).
	exe=$top/examples/blitz/todos-dev
	if (cd "$top/examples/blitz" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" BOINK_DEV=1 "$top/bin/boink-build" todos.roc --output="$exe" > "$dir/todos-dev.build" 2>&1) && [ -x "$exe" ]; then
		local st=$dir/keep/dev-state code=0
		(cd "$ROOT" && BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/dev/keep-save.txt" > "$dir/keep-save.out" 2> "$dir/keep-save.err") || code=$?
		[ $code -eq 0 ] && (cd "$ROOT" && BOINK_DEV_STATE="$st" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/dev/keep-load.txt" > "$dir/keep-load.out" 2> "$dir/keep-load.err") || code=$?
		if [ $code -eq 0 ] && grep -q 'dev: model kept' "$dir/keep-load.err"; then
			echo "[release-smoke] BOINK_DEV=1 bin/boink-build todos.roc (the dev build): the model kept over a restart ($(grep -o 'model kept ([0-9]* bytes)' "$dir/keep-load.err"))"
		else
			bad "todos, the dev build: the kept model (exit $code)"
			grep -h -A3 FAIL "$dir/keep-save.out" "$dir/keep-load.out" 2> /dev/null | head -12
			grep -h 'dev:' "$dir/keep-save.err" "$dir/keep-load.err" 2> /dev/null | head
		fi
	else
		bad "BOINK_DEV=1 bin/boink-build todos.roc (the dev build)"
		tail -15 "$dir/todos-dev.build"
	fi
	# The production build of the same todos has no dev mode: with BOINK_DEV_STATE set it
	# writes no state and no model.
	exe=$top/examples/blitz/todos-plain
	if (cd "$top/examples/blitz" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" "$top/bin/boink-build" todos.roc --output="$exe" > "$dir/todos-plain.build" 2>&1) && [ -x "$exe" ]; then
		local stp=$dir/plain/dev-state code=0
		(cd "$ROOT" && BOINK_DEV_STATE="$stp" timeout 60 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/dev/keep-save.txt" > "$dir/plain-save.out" 2> "$dir/plain-save.err") || code=$?
		if ! grep -q '\[host\] dev:' "$dir/plain-save.err" && [ ! -e "$stp" ] && [ ! -e "$stp.model" ]; then
			echo "[release-smoke] bin/boink-build todos.roc (production): no dev mode with BOINK_DEV_STATE set (no state, no model)"
		else
			bad "bin/boink-build todos.roc (production) ran dev mode (exit $code)"
			grep -h 'dev:' "$dir/plain-save.err" 2> /dev/null | head
		fi
	else
		bad "bin/boink-build todos.roc (production)"
		tail -15 "$dir/todos-plain.build"
	fi
	# A template app with its `ops` (bin/boink-build: bin/boink), then a copy whose `main`
	# leaves `ops` out; both run the sets script under the debug check. With `ops` the app
	# skips the holes its read sets rule out, so it calls fewer.
	local tdir=$top/examples/blitz/todomvc_tpl f calls_ops= calls_view=
	sed 's/^main = App\.{ init!, view, ops }$/main = App.{ init!, view }/' "$tdir/app.roc" > "$tdir/view.roc"
	grep -qx 'main = App.{ init!, view }' "$tdir/view.roc" || bad "todomvc_tpl: no copy without ops (its main changed)"
	for f in ops view; do
		exe=$tdir/app-$f
		local src=app.roc
		[ $f = ops ] || src=view.roc
		if (cd "$tdir" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" "$top/bin/boink-build" $src --output="$exe" > "$dir/todomvc_tpl-$f.build" 2>&1) && [ -x "$exe" ]; then
			echo "[release-smoke] bin/boink-build examples/blitz/todomvc_tpl/$src: $(du -h "$exe" | cut -f1)"
		else
			bad "bin/boink-build todomvc_tpl/$src"
			tail -15 "$dir/todomvc_tpl-$f.build"
			continue
		fi
		local got=$dir/todomvc_tpl-$f.out code=0
		(cd "$ROOT" && cap env BOINK_ALLOC_TAG=$f BOINK_UI_TRACE="$dir/todomvc_tpl-$f.trace" timeout 120 "$exe" --boink-check --boink-ui "$ROOT/tests/blitz/sets/todomvc.txt" > "$got" 2> "$got.err") || code=$?
		if [ $code -ne 0 ]; then
			bad "todomvc_tpl ($src): tests/blitz/sets/todomvc.txt (exit $code)"
			grep -A3 FAIL "$got" | head -12
			continue
		fi
		local c
		c=$(awk '/^calls /{s+=$2} END{print s+0}' "$dir/todomvc_tpl-$f.trace")
		if [ $f = ops ]; then calls_ops=$c; else calls_view=$c; fi
	done
	if [ -n "$calls_ops" ] && [ -n "$calls_view" ]; then
		if [ "$calls_ops" -lt "$calls_view" ]; then
			echo "[release-smoke] todomvc_tpl: the sets script passes with and without ops (and their allocation limits); hole calls $calls_ops with ops, $calls_view without"
		else
			bad "todomvc_tpl: $calls_ops hole calls with ops, $calls_view without (ops was not used)"
		fi
	fi
	# Dev mode level 2 with the SDK: the dev build of todomvc_tpl (BOINK_DEV=1 bin/boink-build);
	# a dev-specs file there at the start (the h1 text "my todos", made by
	# tests/blitz/dev/specs.zig with boink's encoder) is swapped in with no build.
	exe=$tdir/app-dev
	if (cd "$tdir" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" BOINK_DEV=1 "$top/bin/boink-build" app.roc --output="$exe" > "$dir/todomvc_tpl-dev.build" 2>&1) && [ -x "$exe" ]; then
		local sd=$dir/dev-specs tool=$REL/specs-tool/bin/specs-tool
		mkdir -p "$sd/state"
		sed 's#<h1>todos</h1>#<h1>my todos</h1>#' "$tdir/TodoMvc.boink" > "$sd/TodoMvc.boink"
		printf '%s\n' 'args "0"' 'expect count ".todo-list li" 0' 'until 20000 expect text h1 "my todos"' 'type .new-todo "milk"' 'key Enter' 'expect count ".todo-list li" 1' > "$sd/specs.txt"
		code=0
		cap env ZIG_GLOBAL_CACHE_DIR="$ROOT/.tmp/blitz/zig-global-cache" "$ROOT/tools/zig/zig" build specs-tool --build-file "$ROOT/zig/boink/build.zig" -Dversion="$("$ROOT/scripts/zon-version.sh")" \
			--prefix "$REL/specs-tool" --cache-dir "$REL/zig-cache" > "$sd/tool.log" 2>&1 \
			&& "$top/bin/boink" emit "$sd/TodoMvc.boink" > "$sd/TodoMvc.roc" \
			&& "$tool" "$tdir/.boink/app/TodoMvc.roc" "$sd/TodoMvc.roc" 1 1 "$sd/state/dev-specs" 2>> "$sd/tool.log" || code=$?
		[ $code -eq 0 ] && (cd "$ROOT" && cap env BOINK_DEV_STATE="$sd/state/dev-state" BOINK_DEV_BUILD=1 timeout 60 "$exe" --boink-check --boink-ui "$sd/specs.txt" > "$sd/out" 2> "$sd/err") || code=$?
		if [ $code -eq 0 ] && grep -q '\[host\] dev: markup 1 swapped' "$sd/err"; then
			echo "[release-smoke] BOINK_DEV=1 bin/boink-build todomvc_tpl (the dev build): new markup swapped in with no build ($(grep -o 'markup 1 swapped ([0-9]* ops)' "$sd/err"))"
		else
			bad "todomvc_tpl, the dev build: the dev-specs swap (exit $code)"
			cat "$sd/tool.log"
			grep -h -A3 FAIL "$sd/out" 2> /dev/null | head -12
			grep -h 'dev:\|check:\|live' "$sd/err" 2> /dev/null | head
		fi
	else
		bad "BOINK_DEV=1 bin/boink-build todomvc_tpl (the dev build)"
		tail -15 "$dir/todomvc_tpl-dev.build"
	fi
	# The size-and-symbol test (FL1b, F3): production executables carry no dev mode.
	sed 's/^main = App\.{ init!, view, keep }$/main = App.{ init!, view }/' "$top/examples/blitz/todos.roc" > "$top/examples/blitz/todos_nokeep.roc"
	exe=$top/examples/blitz/todos_nokeep
	if ! grep -qx 'main = App.{ init!, view }' "$exe.roc" || ! (cd "$(dirname "$exe")" && cap env -i PATH="$path" HOME="$home" TMPDIR="$TMPDIR" roc build $ROC_LOWER --opt=speed todos_nokeep.roc > "$dir/todos_nokeep.build" 2>&1); then
		bad "todos without keep (its main changed, or roc build)"
		tail -15 "$dir/todos_nokeep.build" 2> /dev/null
	fi
	dev_free "$top/examples/blitz/counter" "$top/examples/blitz/todos" "$tdir/app-ops" "$exe" || fails=$((fails + 1))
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

# The size-and-symbol test (docs/BUILD_FLAVORS.md, FL1b step F3): the production builds of
# counter, todos (it gives `keep`) and todomvc_tpl (its `ops`) carry no dev mode. Dev mode is
# linked only through `roc_dev` (`Host.dev!`, which only an app whose `main` has `dev` calls),
# so: no `devimpl`, `dev_swap`/`devSwap` or `roc_dev` symbol before strip, no "dev: " text,
# each stripped size at most its line in tests/blitz/release-sizes.txt (`name bytes`), and
# todos the stripped size of todos without `keep` (the platform reads `keep` only in a dev
# build, so the compiler drops it and its codec). Also `scripts/package-blitz.sh dev-free EXE...`.
dev_free() { # counter todos todomvc_tpl todos_nokeep
	local fails=0 exe name want got syms n sizes=${RELEASE_SIZES:-$ROOT/tests/blitz/release-sizes.txt}
	local -A st=()
	for exe in "$@"; do
		[ -x "$exe" ] || { echo "[release-smoke] FAIL: dev-free: no $exe"; fails=$((fails + 1)); continue; }
		syms=$(nm "$exe" 2> /dev/null | grep -E 'devimpl|dev_swap|devSwap|devDeinit|roc_dev' | head -5 || true)
		[ -z "$syms" ] || { echo "[release-smoke] FAIL: dev-free: $exe has dev-mode symbols: $(echo $syms)"; fails=$((fails + 1)); }
		n=$(grep -acE '(^|[^_a-zA-Z])dev: ' "$exe" || true)
		[ "$n" = 0 ] || { echo "[release-smoke] FAIL: dev-free: $exe has the text \"dev: \" ($n lines)"; fails=$((fails + 1)); }
		strip -o "$exe.dev-free" "$exe"
		st[$exe]=$(stat -c %s "$exe.dev-free")
	done
	for exe in "$1" "$2" "$3"; do
		name=$(basename "$exe")
		[ "$name" != app-ops ] || name=todomvc_tpl
		want=$(awk -v n="$name" '$1 == n { print $2 }' "$sizes")
		got=${st[$exe]:-}
		[ -n "$got" ] || continue
		if [ -z "$want" ]; then
			echo "[release-smoke] FAIL: dev-free: no size of $name in $sizes"; fails=$((fails + 1))
		elif [ "$got" -gt "$want" ]; then
			echo "[release-smoke] FAIL: dev-free: $name is $got bytes stripped, over $want ($sizes)"; fails=$((fails + 1))
		fi
	done
	if [ -n "${st[$2]:-}" ] && [ "${st[$2]}" != "${st[$4]:-}" ]; then
		echo "[release-smoke] FAIL: dev-free: todos is ${st[$2]} bytes stripped, todos without keep ${st[$4]:-none}: production carries keep"; fails=$((fails + 1))
	fi
	[ $fails -eq 0 ] || return 1
	echo "[release-smoke] dev-free: production counter ${st[$1]}, todos ${st[$2]} (= todos without keep), todomvc_tpl ${st[$3]} bytes stripped (at most tests/blitz/release-sizes.txt); no dev-mode symbol, no \"dev: \" text"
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
dev-free) [ $# -eq 4 ] || { echo "usage: package-blitz.sh dev-free COUNTER TODOS TODOMVC_TPL TODOS_NOKEEP" >&2; exit 2; }; dev_free "$@" ;;
window-check)
	[ $# -eq 1 ] && [ -x "$1" ] || { echo "package-blitz: window-check EXE: EXE is a build of examples/blitz/windows.roc" >&2; exit 2; }
	exe=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
	rm -rf "$REL/window-check"
	mkdir -p "$REL/window-check"
	window_check "$exe" "$REL/window-check"
	;;
strip-archive)
	[ $# -gt 0 ] || { echo "usage: package-blitz.sh strip-archive LIB..." >&2; exit 2; }
	for f in "$@"; do
		case $f in /*) ;; *) f=$ROOT/$f ;; esac
		strip_archive "$f" || exit 1
	done
	;;
sizes) sizes ;;
*)
	sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
