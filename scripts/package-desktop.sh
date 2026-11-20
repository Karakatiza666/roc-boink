#!/usr/bin/env bash
# Desktop release packaging (docs/gpu/DESIGN.md phase 17 and "Batch 3C"; improve-C 9).
#
# Release path B: the platform carries a prebuilt, stripped host in targets/x64glibc/, so
# `roc build app.roc` alone makes the executable (no Zig, no checkout). The host links
# against stub C libraries (glibc 2.31 symbol versions, made by Zig), and the executable
# uses the system's glibc at run time (any x86_64 Linux with glibc 2.31 or newer).
#
#   scripts/package-desktop.sh sdk [version] [out_dir]
#       The SDK archive dist/desktop-<version>/shpadoinkle-desktop-<version>.tar.gz:
#         shpadoinkle-desktop/   the platform (Roc modules, targets/x64glibc: libhost.a,
#                                libSDL3.a, crt1.o, the libc stubs); its target is an
#                                executable (path B)
#         shpadoinkle-desktop-headless/  the same with the headless host (no window, no
#                                SDL: tool mode and tests; 3 MB instead of 13 MB)
#         shpadoinkle/, shpadoinkle-dvui/   packages/core and packages/dvui
#         examples/              examples/desktop with headers pointing at the folders above
#         THIRD_PARTY_LICENSES.md
#       Unpack it anywhere: `roc build examples/counter.roc && ./counter`.
#   scripts/package-desktop.sh smoke [version]
#       `sdk`, then the release smoke test in a fresh directory: unpack the archive, `roc
#       build` stdio, counter, notes and widgets against it (path B, the window host) and
#       lines against the headless flavor, run stdio and lines with `--run` (output and
#       exit check) and counter with `--smoke`, check that the window binary links SDL
#       statically and carries no debug info, and (with a display) run widgets from /
#       with its assets folder moved away: its embedded image must be on screen.
#   scripts/package-desktop.sh app APP.roc [out_dir]
#       One app as a tarball: bin/<app> (stripped, the window host; its images and fonts
#       are compiled in with Roc's file import, so no assets folder ships next to it),
#       share/applications/<app>.desktop, share/icons/<app>.png (APP_ICON, else the app's
#       assets/icon.png or assets/dot.png, else none), THIRD_PARTY_LICENSES.md. Built from
#       the checkout (path A: zig cc host + app).
#
# Needs: tools/zig/zig, tools/roc/roc, python3, tar, gzip. Every build runs in a capped
# scope (systemd-run, MemoryMax=16G, no swap, a time limit); TMPDIR is .tmp/tmp.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
export TMPDIR="$root/.tmp/tmp"
mkdir -p "$TMPDIR"
zig="$root/tools/zig/zig"
roc="${ROC:-$root/tools/roc/roc}"
cap() { systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout "${CAP_TIMEOUT:-900}" "$@"; }
GLIBC=2.31

# Copy the C runtime start file and the glibc stub libraries Zig makes for x86_64 glibc
# $GLIBC into $1 (found in Zig's verbose link line of an empty program).
crt_files() {
	local dir=$1 work="$root/.tmp/desktop-crt"
	rm -rf "$work"
	mkdir -p "$work"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	local line
	line=$(cd "$work" && cap "$zig" cc -target "x86_64-linux-gnu.$GLIBC" t.c -o t -lm -lpthread -ldl --verbose 2>&1 | tr ' ' '\n')
	for f in crt1.o libc_nonshared.a libc.so.6 libm.so.6 libpthread.so.0 libdl.so.2; do
		local p
		p=$(printf '%s\n' "$line" | grep "/$f\$" | head -1)
		[ -n "$p" ] && [ -f "$p" ] || { echo "package-desktop: $f not in zig's link line" >&2; exit 1; }
		cp "$p" "$dir/$f"
	done
}

# Zig's libunwind for x86_64 glibc $GLIBC into $1 (AccessKit is Rust: it needs an unwinder).
unwind_lib() {
	local dir=$1 work="$root/.tmp/desktop-unwind"
	rm -rf "$work"
	mkdir -p "$work"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	local p
	p=$(cd "$work" && cap "$zig" cc -target "x86_64-linux-gnu.$GLIBC" t.c -o t -lunwind --verbose 2>&1 | tr ' ' '\n' | grep '/libunwind\.a$' | head -1)
	[ -n "$p" ] && [ -f "$p" ] || { echo "package-desktop: libunwind.a not in zig's link line" >&2; exit 1; }
	cp "$p" "$dir/libunwind.a"
	rm -rf "$work"
}

# The window host was built with AccessKit (-Daccesskit, the default) when it calls it.
has_accesskit() { # libhost.a
	# (grep without -q: an early exit would kill nm with SIGPIPE, a failure under pipefail.)
	command -v nm > /dev/null && nm "$1" 2>/dev/null | grep ' U accesskit_unix_adapter_new' > /dev/null
}

# SDL's archive comes with debug info, and roc has no strip option: rebuild the archive
# from its members without it (binutils' strip cannot take Zig's member paths directly).
strip_archive() { # lib.a
	command -v strip > /dev/null && command -v ar > /dev/null || { echo "package-desktop: no binutils (strip, ar): $1 keeps its debug info" >&2; return 0; }
	local lib=$1 work="$root/.tmp/desktop-strip"
	rm -rf "$work"
	mkdir -p "$work"
	# Every member, by position (two members may share a name), as NNNN_name.o.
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
    open(os.path.join(out, "%04d_%s" % (n, name)), "wb").write(body)
PY
	strip --strip-debug "$work"/*.o
	rm -f "$lib"
	(cd "$work" && ar rcs "$lib" ./*.o)
	rm -rf "$work"
}

# Replace the text $2 by $3 in file $1; fail when $2 is not there.
replace() {
	python3 -I - "$1" "$2" "$3" <<'EOF'
import sys
path, old, new = sys.argv[1:]
s = open(path).read()
if old not in s:
    sys.exit(f"{path}: text not found: {old!r}")
open(path, "w").write(s.replace(old, new))
EOF
}

licenses() { # out_file
	local out=$1
	{
		echo "# Third-party licenses"
		echo
		echo "A Shpadoinkle desktop executable contains code from these projects."
		echo
		section() { # name file [where to find it]
			echo "## $1"
			echo
			if [ -f "$2" ]; then
				echo '```'
				cat "$2"
				echo '```'
			else
				echo "(license file not found at build time${2:+: $2}; ${3:-see the project})"
			fi
			echo
		}
		section "DVUI (MIT)" "$(ls -d zig-pkg/dvui-*/LICENSE 2>/dev/null | head -1)"
		section "SDL 3 (zlib)" "$(grep -l 'Sam Lantinga' zig-pkg/*/LICENSE.txt 2>/dev/null | head -1)"
		section "stb_truetype, stb_image (public domain or MIT, vendored by DVUI)" "$(ls zig-pkg/dvui-*/vendor/stb/stb_truetype.h 2>/dev/null | head -1 | sed 's/x$/x/')"
		section "AccessKit (MIT or Apache-2.0; accessibility, linked unless built with -Daccesskit=false)" "$(ls zig-pkg/*/AUTHORS 2>/dev/null | xargs -r grep -l 'accesskit-c' 2>/dev/null | head -1 | sed 's#AUTHORS$#LICENSE-MIT#')" "https://github.com/AccessKit/accesskit-c; the Rust crates it links are listed in its Cargo.lock"
		section "tls-records (the TLS 1.2/1.3 record layer)" "zig/tls-records/LICENSE"
		section "Zig standard library and compiler_rt (MIT)" "tools/zig/LICENSE"
		section "Roc builtins (UPL-1.0)" "${ROC_LICENSE:-$root/../roc-up1115/LICENSE}" "the Universal Permissive License 1.0, https://github.com/roc-lang/roc/blob/main/LICENSE; set ROC_LICENSE to a Roc checkout's LICENSE"
	} > "$out"
}

# The stb header carries its license at its end: keep only that part in the licenses file.
fix_stb() { # licenses file
	python3 -I - "$1" <<'EOF'
import re, sys
p = sys.argv[1]
s = open(p).read()
m = re.search(r"(## stb_truetype.*?\n\n```\n)(.*?)(\n```)", s, re.S)
if m:
    body = m.group(2)
    at = body.rfind("This software is available under 2 licenses")
    lic = body[at:] if at >= 0 else "See stb_truetype.h: public domain (unlicense) or MIT."
    lic = lic.split("*/")[0].rstrip()
    s = s[:m.start(2)] + lic + s[m.end(2):]
open(p, "w").write(s)
EOF
}

sdk() {
	local version=${1:-0.0.1} out=${2:-dist/desktop-${1:-0.0.1}}
	local name="shpadoinkle-desktop-$version"
	local stage="$root/.tmp/desktop-release/$name"
	if [ -z "${SKIP_BUILD:-}" ]; then
		echo "[package-desktop] zig build desktop-release -Ddesktop" >&2
		cap "$zig" build desktop-release -Ddesktop >&2
	fi
	for f in headless/libhost.a window/libhost.a window/libSDL3.a; do
		[ -f "zig-out/desktop-release/$f" ] || { echo "package-desktop: zig-out/desktop-release/$f missing (zig build desktop-release -Ddesktop)" >&2; exit 1; }
	done
	rm -rf "$stage"
	mkdir -p "$stage/shpadoinkle" "$stage/shpadoinkle-dvui" "$stage/examples"
	cp packages/core/*.roc "$stage/shpadoinkle/"
	cp packages/dvui/*.roc "$stage/shpadoinkle-dvui/"
	# CSS M2: the Tailwind preset, and the pinned Tailwind CLI's fetch script.
	cp packages/dvui/shpadoinkle.css "$stage/shpadoinkle-dvui/"
	mkdir -p "$stage/scripts"
	cp scripts/tailwind.sh "$stage/scripts/"
	replace "$stage/shpadoinkle-dvui/main.roc" 'core: "../core/main.roc"' 'core: "../shpadoinkle/main.roc"'
	for flavor in shpadoinkle-desktop shpadoinkle-desktop-headless; do
		local dir="$stage/$flavor"
		mkdir -p "$dir/targets/x64glibc"
		cp platforms/desktop/*.roc "$dir/"
		replace "$dir/main.roc" 'core: "../../packages/core/main.roc"' 'core: "../shpadoinkle/main.roc"'
		crt_files "$dir/targets/x64glibc"
		# Zig builds them with debug info (and the build machine's paths in it).
		strip_archive "$dir/targets/x64glibc/libc_nonshared.a"
		command -v strip > /dev/null && strip --strip-debug "$dir/targets/x64glibc/crt1.o"
		local libs='"libhost.a", app,'
		if [ "$flavor" = shpadoinkle-desktop ]; then
			cp zig-out/desktop-release/window/libhost.a zig-out/desktop-release/window/libSDL3.a "$dir/targets/x64glibc/"
			strip_archive "$dir/targets/x64glibc/libSDL3.a"
			libs='"libhost.a", app, "libSDL3.a",'
			# Accessibility: AccessKit's prebuilt library (44 MB, 7.6 MB without its debug
			# info) and the unwinder it needs.
			if has_accesskit zig-out/desktop-release/window/libhost.a; then
				[ -f zig-out/desktop-release/window/libaccesskit.a ] || { echo "package-desktop: the window host uses AccessKit but zig-out/desktop-release/window/libaccesskit.a is missing" >&2; exit 1; }
				cp zig-out/desktop-release/window/libaccesskit.a "$dir/targets/x64glibc/"
				chmod u+w "$dir/targets/x64glibc/libaccesskit.a"
				command -v strip > /dev/null && strip --strip-debug "$dir/targets/x64glibc/libaccesskit.a"
				unwind_lib "$dir/targets/x64glibc"
				strip_archive "$dir/targets/x64glibc/libunwind.a"
				libs='"libhost.a", app, "libSDL3.a", "libaccesskit.a", "libunwind.a",'
			fi
		else
			cp zig-out/desktop-release/headless/libhost.a "$dir/targets/x64glibc/"
		fi
		replace "$dir/main.roc" '		x64glibc: {
			inputs: [app],
			output: Archive,
		},' "		# Release path B: a prebuilt host, so \`roc build\` makes the executable.
		x64glibc: {
			inputs: [\"crt1.o\", $libs \"libc_nonshared.a\", \"libm.so.6\", \"libpthread.so.0\", \"libdl.so.2\", \"libc.so.6\"],
		},"
	done
	# The examples, with headers pointing at the folders of the archive.
	for f in examples/desktop/*.roc examples/desktop/*.test.txt examples/desktop/*.test.expected; do
		[ -f "$f" ] && cp "$f" "$stage/examples/"
	done
	[ -d examples/desktop/assets ] && cp -r examples/desktop/assets "$stage/examples/"
	for f in "$stage"/examples/*.roc; do
		replace "$f" 'pf: platform "../../platforms/desktop/main.roc"' 'pf: platform "../shpadoinkle-desktop/main.roc"'
		replace "$f" 'core: "../../packages/core/main.roc"' 'core: "../shpadoinkle/main.roc"'
		if grep -q 'dvui: "../../packages/dvui/main.roc"' "$f"; then
			replace "$f" 'dvui: "../../packages/dvui/main.roc"' 'dvui: "../shpadoinkle-dvui/main.roc"'
		fi
	done
	# CSS M2: the Tailwind todos (examples/tailwind/: app.css, the generated tw.css, todos.roc).
	mkdir -p "$stage/examples/tailwind"
	cp examples/desktop/tailwind/todos.roc examples/desktop/tailwind/app.css examples/desktop/tailwind/tw.css examples/desktop/tailwind/todos.html "$stage/examples/tailwind/"
	replace "$stage/examples/tailwind/todos.roc" 'pf: platform "../../../platforms/desktop/main.roc"' 'pf: platform "../../shpadoinkle-desktop/main.roc"'
	replace "$stage/examples/tailwind/todos.roc" 'core: "../../../packages/core/main.roc"' 'core: "../../shpadoinkle/main.roc"'
	replace "$stage/examples/tailwind/todos.roc" 'dvui: "../../../packages/dvui/main.roc"' 'dvui: "../../shpadoinkle-dvui/main.roc"'
	replace "$stage/examples/tailwind/app.css" '@import "../../../packages/dvui/shpadoinkle.css";' '@import "../../shpadoinkle-dvui/shpadoinkle.css";'
	licenses "$stage/THIRD_PARTY_LICENSES.md"
	fix_stb "$stage/THIRD_PARTY_LICENSES.md"
	cat > "$stage/README.md" <<EOF
# Shpadoinkle desktop $version (x86_64 Linux, glibc 2.31 or newer)

    cd examples
    roc build counter.roc && ./counter          # a window
    roc build lines.roc && ./lines --shp-run    # tool mode (headless)

Roc: $(grep -o 'nightly-[0-9a-z-]*' platforms/desktop/main.roc | head -1). An app's header:

    app [Model, init!, view] {
        pf: platform "<this folder>/shpadoinkle-desktop/main.roc",
        core: "<this folder>/shpadoinkle/main.roc",
        dvui: "<this folder>/shpadoinkle-dvui/main.roc",
    }

Tailwind (examples/tailwind/): \`tw.css\` is Tailwind's output, compiled into the app by
\`import "tw.css" as tw : Str\`. After a class change, regenerate it with the pinned
Tailwind CLI (downloaded on first use into tools/, SHA-256 checked), then build:

    scripts/tailwind.sh -i examples/tailwind/app.css -o examples/tailwind/tw.css
    cd examples/tailwind && roc build todos.roc && ./todos

\`shpadoinkle-desktop-headless\` is the same platform without the window (no SDL):
smaller executables for command-line tools and CI. Guide: docs/desktop/README.md of the
repository. Licenses of the code inside an executable: THIRD_PARTY_LICENSES.md.
EOF
	mkdir -p "$out"
	out=$(cd "$out" && pwd)
	tar -C "$root/.tmp/desktop-release" -czf "$out/$name.tar.gz" "$name"
	echo "[package-desktop] $out/$name.tar.gz ($(du -h "$out/$name.tar.gz" | cut -f1))" >&2
	printf '%s\n' "$out/$name.tar.gz"
}

# True when PNG $1 has at least $5 pixels within 12 of the color $2 $3 $4.
png_has_color() {
	python3 -I - "$@" <<'PY'
import struct, sys, zlib
path, r, g, b, need = sys.argv[1], *map(int, sys.argv[2:6])
d = open(path, "rb").read()
at, idat, w, h, ct = 8, b"", 0, 0, 0
while at < len(d):
    n, = struct.unpack(">I", d[at:at + 4])
    kind, body = d[at + 4:at + 8], d[at + 8:at + 8 + n]
    at += 12 + n
    if kind == b"IHDR":
        w, h, depth, ct = struct.unpack(">IIBB", body[:10])
    elif kind == b"IDAT":
        idat += body
bpp = {6: 4, 2: 3}[ct]
raw, stride, prev, p, hits = zlib.decompress(idat), w * bpp, bytearray(w * bpp), 0, 0
for _ in range(h):
    f, line = raw[p], bytearray(raw[p + 1:p + 1 + stride])
    p += 1 + stride
    for x in range(stride):
        a = line[x - bpp] if x >= bpp else 0
        up, ul = prev[x], (prev[x - bpp] if x >= bpp else 0)
        if f == 1:
            line[x] = (line[x] + a) & 255
        elif f == 2:
            line[x] = (line[x] + up) & 255
        elif f == 3:
            line[x] = (line[x] + (a + up) // 2) & 255
        elif f == 4:
            pa, pb, pc = abs(up - ul), abs(a - ul), abs(a + up - 2 * ul)
            line[x] = (line[x] + (a if pa <= pb and pa <= pc else up if pb <= pc else ul)) & 255
    for x in range(0, stride, bpp):
        if abs(line[x] - r) <= 12 and abs(line[x + 1] - g) <= 12 and abs(line[x + 2] - b) <= 12:
            hits += 1
    prev = line
print(f"[release-smoke] {path}: {hits} pixels of {r},{g},{b}", file=sys.stderr)
sys.exit(0 if hits >= need else 1)
PY
}

smoke() {
	local version=${1:-0.0.0-smoke}
	local archive
	archive=$(sdk "$version" "$root/.tmp/desktop-release/dist")
	local dir="$root/.tmp/desktop-release/smoke.$$"
	rm -rf "$dir"
	mkdir -p "$dir"
	[ -n "${KEEP:-}" ] || trap 'rm -rf "$dir"' RETURN
	tar -C "$dir" -xzf "$archive"
	local top="$dir/shpadoinkle-desktop-$version"
	local ex="$top/examples"
	local fails=0
	bad() { echo "[release-smoke] FAIL: $*"; fails=$((fails + 1)); }
	for app in stdio counter notes widgets; do
		if (cd "$ex" && cap "$roc" build --no-cache --opt=speed "$app.roc" > "$dir/$app.build" 2>&1) && [ -x "$ex/$app" ]; then
			echo "[release-smoke] roc build $app.roc (path B, window host): $(du -h "$ex/$app" | cut -f1)"
		else
			bad "roc build $app.roc"
			tail -15 "$dir/$app.build"
		fi
	done
	# The headless flavor: lines.roc with its header moved to it.
	sed 's#"../shpadoinkle-desktop/main.roc"#"../shpadoinkle-desktop-headless/main.roc"#' "$ex/lines.roc" > "$ex/lines_headless.roc"
	if (cd "$ex" && cap "$roc" build --no-cache --opt=speed lines_headless.roc > "$dir/lines.build" 2>&1) && [ -x "$ex/lines_headless" ]; then
		echo "[release-smoke] roc build lines.roc (path B, headless host): $(du -h "$ex/lines_headless" | cut -f1)"
	else
		bad "roc build lines_headless.roc"
		tail -15 "$dir/lines.build"
	fi
	if [ -x "$ex/stdio" ]; then
		got=$(printf 'one\ntwo\n' | SHP_CHECK=1 SHP_LOG=0 timeout 30 "$ex/stdio" --shp-run 2> "$dir/stdio.err")
		code=$?
		if [ $code -ne 0 ] || [ "$got" != "$(printf 'ONE\nTWO')" ] || ! grep -q 'exit check: code 0, live 0' "$dir/stdio.err"; then
			bad "stdio --shp-run: exit $code, output: $got"
			cat "$dir/stdio.err"
		else
			echo "[release-smoke] stdio --shp-run: output and exit check pass"
		fi
	fi
	if [ -x "$ex/lines_headless" ]; then
		SHP_CHECK=1 SHP_LOG=0 timeout 30 "$ex/lines_headless" --shp-run < /dev/null > "$dir/lines.out" 2> "$dir/lines.err"
		code=$?
		if [ $code -ne 0 ] || [ -s "$dir/lines.out" ]; then bad "lines (headless) with empty input: exit $code"; cat "$dir/lines.err"; else echo "[release-smoke] lines --shp-run (headless flavor, empty input): exit 0"; fi
	fi
	if [ -x "$ex/counter" ]; then
		if timeout 30 "$ex/counter" --smoke > "$dir/counter.ops" 2> "$dir/counter.err" && grep -q '^live 0$' "$dir/counter.ops"; then
			echo "[release-smoke] counter --smoke: template ops, live 0"
		else
			bad "counter --smoke"
			tail -5 "$dir/counter.ops" "$dir/counter.err"
		fi
		dsize=$(readelf -S -W "$ex/counter" | awk '$2 == ".debug_info" { print $6 }')
		if [ -n "$dsize" ] && [ "$((16#$dsize))" -ne 0 ]; then bad "counter has debug info ($((16#$dsize)) bytes)"; fi
		if grep -aq "$root" "$ex/counter"; then bad "counter contains the build machine's path $root"; fi
		if readelf -d "$ex/counter" | grep -q 'libSDL3'; then bad "counter links SDL3 dynamically"; fi
		if ! grep -aq 'SDL_CreateWindow' "$ex/counter"; then bad "counter has no SDL inside"; fi
		echo "[release-smoke] counter: SDL3 inside, no debug info, needs only: $(readelf -d "$ex/counter" | grep NEEDED | sed 's/.*\[\(.*\)\]/\1/' | tr '\n' ' ')"
	fi
	# In a window (X11), when there is a display: the counter's click, and the notes
	# app's Copy and Paste through SDL's clipboard (the window host's hooks).
	if [ -n "${DISPLAY:-}" ] && [ -x "$ex/counter" ] && [ -x "$ex/notes" ]; then
		printf 'expect text label "0"\nclick button#inc\nexpect text label "1"\nclose\n' > "$dir/counter.in"
		if SDL_VIDEO_DRIVER=x11 SHP_LOG=0 SHP_CHECK=1 timeout 60 "$ex/counter" --input "$dir/counter.in" > "$dir/counter.win" 2>&1 && grep -q 'exit check: code 0' "$dir/counter.win"; then
			echo "[release-smoke] counter in a window: a click, exit check"
		else
			bad "counter in a window"
			tail -8 "$dir/counter.win"
		fi
		printf 'type #text "abc"\nclick #copy\nuntil 3000 expect text #status "copied "\nclick #paste\nuntil 3000 expect attr #text value "abcabc"\nclose\n' > "$dir/notes.in"
		if SDL_VIDEO_DRIVER=x11 SHP_LOG=0 SHP_CHECK=1 timeout 60 "$ex/notes" --input "$dir/notes.in" > "$dir/notes.win" 2>&1 && grep -q 'exit check: code 0' "$dir/notes.win"; then
			echo "[release-smoke] notes in a window: Copy and Paste through the system clipboard"
		else
			bad "notes in a window (clipboard)"
			tail -12 "$dir/notes.win"
		fi
	fi
	# Wayland decorations (decor.zig): the prebuilt counter natively on Wayland with the
	# title bar the host draws where the compositor has no server-side decorations (forced
	# with SHP_DECOR=app so it runs on any compositor): the bar drags, the edges resize,
	# its maximize works, its close ends the app. No libdecor or GTK is needed.
	if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -x "$ex/counter" ]; then
		printf 'expect decor app\nexpect hit 100 12 draggable\nexpect hit -2 -2 resize_bottom_right\nclick button#inc\nexpect text label "1"\ndecor maximize\nuntil 3000 expect maximized true\ndecor maximize\nuntil 3000 expect maximized false\ndecor close\nwait 3000\n' > "$dir/counter-wl.in"
		if SHP_VIDEO=wayland SHP_DECOR=app SHP_LOG=0 SHP_CHECK=1 timeout 60 "$ex/counter" --input "$dir/counter-wl.in" > "$dir/counter-wl.win" 2>&1 && grep -q 'exit check: code 0' "$dir/counter-wl.win"; then
			echo "[release-smoke] counter on Wayland: the app-drawn title bar (hit test, maximize, close)"
		else
			bad "counter on Wayland (decorations)"
			tail -12 "$dir/counter-wl.win"
		fi
	fi
	# Embedded assets: the widgets example shows assets/dot.png compiled into it. Run
	# from / with no assets folder anywhere near: the image must be on screen (its
	# orange in the screenshot) and no `<image> src: no asset` check line.
	if [ -n "${DISPLAY:-}" ] && [ -x "$ex/widgets" ]; then
		mv "$ex/assets" "$ex/assets.moved"
		printf 'expect count image 1\nscreenshot "%s"\nclose\n' "$dir/widgets.png" > "$dir/widgets.in"
		if (cd / && SDL_VIDEO_DRIVER=x11 SHP_LOG=0 SHP_CHECK=1 timeout 60 "$ex/widgets" --input "$dir/widgets.in") > "$dir/widgets.win" 2>&1 && grep -q 'exit check: code 0' "$dir/widgets.win" && png_has_color "$dir/widgets.png" 240 180 40 40; then
			echo "[release-smoke] widgets from /: its embedded image is on screen ($(du -h "$ex/widgets" | cut -f1))"
		else
			bad "widgets from / (embedded image)"
			tail -12 "$dir/widgets.win"
		fi
		mv "$ex/assets.moved" "$ex/assets"
	fi
	if [ $fails -ne 0 ]; then
		echo "[release-smoke] $fails failure(s)"
		return 1
	fi
	echo "[release-smoke] all passed: $(basename "$archive") builds and runs its examples with roc alone"
}

app() {
	local src=${1:?usage: package-desktop.sh app APP.roc [out_dir]} out=${2:-dist/apps}
	local name
	name=$(basename "$src" .roc)
	local stage="$root/.tmp/desktop-release/app-$name"
	if [ -z "${SKIP_BUILD:-}" ]; then
		cap "$zig" build desktop-release -Ddesktop >&2
	fi
	rm -rf "$stage"
	mkdir -p "$stage/$name/bin" "$stage/$name/share/applications" "$stage/$name/share/icons"
	cap "$roc" build --no-cache --target=x64glibc --opt=speed --output="$stage/$name.a" "$src" >&2
	local ak=()
	if has_accesskit zig-out/desktop-release/window/libhost.a; then ak=(zig-out/desktop-release/window/libaccesskit.a -lunwind); fi
	cap "$zig" cc -s -o "$stage/$name/bin/$name" zig-out/desktop-release/window/libhost.a "$stage/$name.a" zig-out/desktop-release/window/libSDL3.a "${ak[@]}" -lm -ldl -lpthread >&2
	rm -f "$stage/$name.a"
	# The app's images and fonts are inside the binary (embedded assets); only the
	# desktop entry's icon is a file, for the launcher.
	local assets icon=${APP_ICON:-}
	assets="$(dirname "$src")/assets"
	if [ -z "$icon" ]; then
		for f in "$assets/icon.png" "$assets/dot.png"; do [ -f "$f" ] && { icon=$f; break; }; done
	fi
	if [ -n "$icon" ]; then cp "$icon" "$stage/$name/share/icons/$name.png"; fi
	cat > "$stage/$name/share/applications/$name.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$name
Exec=$name
Icon=$name
Terminal=false
Categories=Utility;
EOF
	licenses "$stage/$name/THIRD_PARTY_LICENSES.md"
	fix_stb "$stage/$name/THIRD_PARTY_LICENSES.md"
	mkdir -p "$out"
	out=$(cd "$out" && pwd)
	tar -C "$stage" -czf "$out/$name-x86_64-linux.tar.gz" "$name"
	echo "[package-desktop] $out/$name-x86_64-linux.tar.gz ($(du -h "$out/$name-x86_64-linux.tar.gz" | cut -f1)), binary $(du -h "$stage/$name/bin/$name" | cut -f1)" >&2
}

cmd=${1:-}
shift || true
case $cmd in
sdk) sdk "$@" ;;
smoke) smoke "$@" ;;
app) app "$@" ;;
*)
	sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
