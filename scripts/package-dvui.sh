#!/usr/bin/env bash
# Desktop release packaging (docs/gpu/DESIGN.md phase 17 and "Batch 3C"; improve-C 9).
#
# Release path B: the platform carries a prebuilt, stripped host in targets/x64glibc/, so
# `roc build app.roc` alone makes the executable (no Zig, no checkout). The host links
# against stub C libraries (glibc 2.31 symbol versions, made by Zig), and the executable
# uses the system's glibc at run time (any x86_64 Linux with glibc 2.31 or newer).
#
#   scripts/package-dvui.sh sdk [version] [out_dir]
#       The SDK archive dist/dvui-<version>/boink-dvui-sdk-<version>.tar.gz:
#         boink-dvui-platform/   the platform (Roc modules, targets/x64glibc: libhost.a,
#                                libSDL3.a, crt1.o, the libc stubs); its target is an
#                                executable (path B)
#         boink-dvui-platform-headless/  the same with the headless host (no window, no
#                                SDL: tool mode and tests; 3 MB instead of 13 MB)
#         boink/, boink-dvui/   packages/core and packages/dvui
#         examples/              examples/dvui with headers pointing at the folders above
#         THIRD_PARTY_LICENSES.md
#       Unpack it anywhere: `roc build examples/counter_l3/app.roc && ./counter`.
#   scripts/package-dvui.sh smoke [version]
#       `sdk`, then the release smoke test in a fresh directory: unpack the archive, `roc
#       build` stdio, counter, notes and widgets against it (path B, the window host) and
#       lines against the headless flavor, run stdio and lines with `--run` (output and
#       exit check) and counter with `--smoke`, check that the window binary links SDL
#       statically and carries no debug info, and (with a display) run widgets from /
#       with its assets folder moved away: its embedded image must be on screen.
#   scripts/package-dvui.sh platform DIR window|headless|gpu CORE [TARGET...]
#       One platform directory from the built hosts (zig-out/dvui-release/): the Roc modules,
#       main.roc with `core: "CORE"` and the targets of release path B, and targets/TARGET/
#       with the host and the C runtime files (with the window host also libSDL3.a, and on
#       x86_64 libaccesskit.a and libunwind.a). TARGET: x64glibc, arm64glibc (the default:
#       both), x64mingw (Windows: the MinGW start file, runtime and import libraries
#       from Zig; zig build dvui-release -Ddvui-target=x86_64-windows-gnu) and arm64mac (the
#       directory that `scripts/release-dvui.sh mac-targets` made on a Mac, in
#       DVUI_MAC_TARGETS: its files and its link line as they are). The SDK takes x64glibc only.
#       `gpu` adds the GPU host of an app that uses core GpuDevice to the window platform in
#       DIR: gpu.roc (main.roc with libhost-gpu.a), targets/TARGET/libhost-gpu.a, gpu/TARGET/
#       with wgpu-native and gpu/wgpu-native.md (dvui-release -Ddvui -Dgpu).
#   scripts/package-dvui.sh dev-platform
#       For `boink dev` of an app on the checkout's platforms/dvui (Linux): the window host
#       (zig build dvui-release -Ddvui) and a platform with it in zig-out/dvui-dev-platform/.
#       No GPU host.
#   scripts/package-dvui.sh license-files DIR
#       LICENSE, THIRD_PARTY_NOTICES.md, THIRD_PARTY_LICENSES.md (the code inside an
#       executable: the host's parts, the C runtime files and the Rust crates of
#       libaccesskit.a, scripts/accesskit-licenses.py) and licenses/ into DIR.
#   scripts/package-dvui.sh app APP.roc [out_dir]
#       One app as a tarball: bin/<app> (stripped, the window host; its images and fonts
#       are compiled in with Roc's file import, so no assets folder ships next to it),
#       share/applications/<app>.desktop, share/icons/<app>.png (APP_ICON, else the app's
#       assets/icon.png or assets/dot.png, else none), THIRD_PARTY_LICENSES.md. Built from
#       the checkout (path A: zig cc host + app).
#
# Needs: tools/zig/zig, tools/roc/roc, python3, tar, gzip, cargo (the license list of libaccesskit.a). Every build runs in a capped
# scope (systemd-run, MemoryMax=16G, no swap, a time limit); TMPDIR is .tmp/tmp.
. "$(dirname "$0")/roc-env.sh"
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
export TMPDIR="$root/.tmp/tmp"
mkdir -p "$TMPDIR"
zig="$root/tools/zig/zig"
roc="${ROC:-$root/tools/roc/roc}"
cap() { systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout "${CAP_TIMEOUT:-900}" "$@"; }
# The small jobs of a platform's stage (link lines of an empty program, the license list): capped where
# systemd-run exists, else only timed, so that `platform` and `license-files` also run without it.
small() { if command -v systemd-run > /dev/null 2>&1; then cap "$@"; else timeout "${CAP_TIMEOUT:-900}" "$@"; fi; }
GLIBC=2.31
# Zig's lib directory (glibc's license texts and start code notice).
zig_lib="$(dirname "$(readlink -f "$zig")")/lib"

# Copy the C runtime start file and the glibc stub libraries Zig makes for $2-linux glibc
# $GLIBC into $1 (found in Zig's verbose link line of an empty program).
crt_files() {
	local dir=$1 arch=$2 work="$root/.tmp/dvui-crt"
	rm -rf "$work"
	mkdir -p "$work"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	local line
	line=$(cd "$work" && small "$zig" cc -target "$arch-linux-gnu.$GLIBC" t.c -o t -lm -lpthread -ldl --verbose 2>&1 | tr ' ' '\n')
	for f in crt1.o libc_nonshared.a libc.so.6 libm.so.6 libpthread.so.0 libdl.so.2; do
		local p
		p=$(printf '%s\n' "$line" | grep "/$f\$" | head -1)
		[ -n "$p" ] && [ -f "$p" ] || { echo "package-dvui: $f not in zig's link line" >&2; exit 1; }
		cp "$p" "$dir/$f"
	done
}

# Zig's libunwind for x86_64 glibc $GLIBC into $1 (AccessKit is Rust: it needs an unwinder).
unwind_lib() {
	local dir=$1 work="$root/.tmp/dvui-unwind"
	rm -rf "$work"
	mkdir -p "$work"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	local p
	p=$(cd "$work" && small "$zig" cc -target "x86_64-linux-gnu.$GLIBC" t.c -o t -lunwind --verbose 2>&1 | tr ' ' '\n' | grep '/libunwind\.a$' | head -1)
	[ -n "$p" ] && [ -f "$p" ] || { echo "package-dvui: libunwind.a not in zig's link line" >&2; exit 1; }
	cp "$p" "$dir/libunwind.a"
	rm -rf "$work"
}

# The window host was built with AccessKit (-Daccesskit, the default) when it calls it.
has_accesskit() { # libhost.a
	# (grep without -q: an early exit would kill nm with SIGPIPE, a failure under pipefail.)
	command -v nm > /dev/null && nm "$1" 2>/dev/null | grep -E ' U accesskit_(unix|windows)_' > /dev/null
}

# The system DLLs the Windows window host calls (its Zig code, SDL3 and AccessKit), and the
# headless host's.
WIN_LIBS_WINDOW="kernel32 user32 shell32 gdi32 advapi32 ntdll crypt32 winmm imm32 version setupapi ole32 oleaut32 api-ms-win-core-synch-l1-2-0"
WIN_LIBS_HEADLESS="kernel32 ntdll crypt32 api-ms-win-core-synch-l1-2-0"

# mingw_files DIR LIB...: the MinGW start file crt2.obj, the C runtime, compiler-rt, the
# unwinder and the import libraries of LIB and of the UCRT, as Zig links an empty program
# for x86_64-windows-gnu, into DIR. Sets mingw_inputs to their names as Roc's inputs list
# (in the order of Zig's link line, crt2.obj first).
mingw_files() {
	local dir=$1 work="$root/.tmp/dvui-mingw" line f args=()
	shift
	rm -rf "$work"
	mkdir -p "$work" "$dir"
	printf 'int main(void){return 0;}\n' > "$work/t.c"
	for f in "$@"; do args+=("-l$f"); done
	line=$(cd "$work" && small "$zig" cc -target x86_64-windows-gnu t.c -o t.exe "${args[@]}" -lunwind --verbose 2>&1 | grep '^lld-link' | tr ' ' '\n')
	mingw_inputs=
	for f in $(printf '%s\n' "$line" | grep -E '/(crt2\.obj|[^/]*\.lib)$' | grep -v '/ubsan_rt\.lib$' | grep -v '/t\.lib$'); do
		case $f in /*) ;; *) f=$work/$f ;; esac
		[ -f "$f" ] || { echo "package-dvui: $f not found (zig's link line)" >&2; exit 1; }
		cp "$f" "$dir/"
		[ "${f##*/}" = crt2.obj ] || mingw_inputs+=" \"${f##*/}\","
	done
	[ -f "$dir/crt2.obj" ] && [ -f "$dir/libmingw32.lib" ] || { echo "package-dvui: no MinGW runtime in zig's link line" >&2; exit 1; }
	rm -rf "$work"
}

# Normalize the staged link inputs in place (scripts/release-normalize.py): Zig and SDL build them
# with debug info (and the build machine's paths in it), and Zig names archive members by their
# cache paths. Each archive is packed again with basenames and deterministic headers, and each
# member, object and shared object loses its debug info.
normalize() { # FILE|DIR...
	python3 -I "$root/scripts/release-normalize.py" "$@"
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
		echo "A Boink desktop executable contains code from these projects."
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
		section "AccessKit (MIT or Apache-2.0; accessibility, linked unless built with -Daccesskit=false)" "$(ls zig-pkg/*/AUTHORS 2>/dev/null | xargs -r grep -l 'accesskit-c' 2>/dev/null | head -1 | sed 's#AUTHORS$#LICENSE-MIT#')" "https://github.com/AccessKit/accesskit-c; the Rust crates and the standard library inside libaccesskit.a are listed below, in \"AccessKit Rust crates\""
		section "tls-records (the TLS 1.2/1.3 record layer)" "zig/tls-records/LICENSE"
		section "Taffy (MIT; its Zig port, zig/taffy, is the engine of \`layout: css\`)" "zig/taffy/LICENSE"
		section "Zig standard library and compiler_rt (MIT)" "zig/boink/licenses/zig-LICENSE"
		echo "## Public Suffix List (MPL-2.0)"
		echo
		echo "The Public Suffix List (\`hostlib/psl/public_suffix_list.dat\`, version 2026-12-13_18-26-49_UTC, commit 52389f110536e0a394bb64e93ed532183506f2da of the list; \`hostlib/psl_gen.zig\` turns it into the trie of the cookie jar): https://publicsuffix.org/list/public_suffix_list.dat, https://github.com/publicsuffix/list. The text of the license follows."
		echo
		section "Public Suffix List license (MPL-2.0)" "hostlib/psl/LICENSE-MPL-2.0"
		echo "## GNU C Library start files (crt1.o, libc_nonshared.a; LGPL-2.1-or-later with the linking exception)"
		echo
		echo "Built by Zig from the GNU C Library (glibc $GLIBC); the source is in Zig (https://ziglang.org), \`lib/libc/glibc/\`. The notice of the start code (\`csu/abi-note.S\`) with its exception is below; the full texts are \`licenses/glibc/LICENSES\` and \`licenses/LGPL-2.1.txt\`. The \`*.so.*\` files of the target are stub libraries (symbol tables made by Zig): an executable uses the system's GNU C Library at run time."
		echo
		echo '```'
		sed -n '1,/\*\//p' "$zig_lib/libc/glibc/csu/abi-note.S"
		echo '```'
		echo
		echo "## LLVM libunwind (libunwind.a; Apache-2.0 WITH LLVM-exception)"
		echo
		echo "Built by Zig from LLVM's libunwind, for AccessKit (its Rust code needs an unwinder). The text is \`licenses/boink/llvm-LICENSE.TXT\`."
		echo
		echo "## Roc builtins (UPL-1.0)"
		echo
		echo "The Roc compiler links its builtins into each app: https://github.com/roc-lang/roc, Copyright © 2019 Richard Feldman and subsequent Roc authors. The license is the Universal Permissive License 1.0, the text of \`LICENSE\`."
		echo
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

# accesskit_licenses DIR: the crates of libaccesskit.a (a Rust static library: its crates and the
# standard library) with their licenses, appended to DIR/THIRD_PARTY_LICENSES.md; the standard
# library's texts go to DIR/licenses/rust/ (scripts/accesskit-licenses.py; the lock file of the
# accesskit-c package in zig-pkg/ pins the crates, cargo reads their sources).
accesskit_licenses() { # dir
	small python3 -I scripts/accesskit-licenses.py "$1" || { echo "package-dvui: the license list of libaccesskit.a is not complete" >&2; exit 1; }
}

# license_files DIR: the license files of a platform (or the SDK) into DIR: LICENSE (Boink, UPL),
# THIRD_PARTY_NOTICES.md (the repository's: Joy in the shared host library, and the rest),
# THIRD_PARTY_LICENSES.md (the code inside an executable) and licenses/: Joy's, glibc's,
# the LGPL 2.1, and Zig's, musl's and LLVM's (licenses/boink/).
license_files() {
	local dir=$1 f
	cp LICENSE THIRD_PARTY_NOTICES.md "$dir/"
	mkdir -p "$dir/licenses/glibc" "$dir/licenses/boink"
	cp -r licenses/. "$dir/licenses/"
	cp "$zig_lib/libc/glibc/LICENSES" "$dir/licenses/glibc/LICENSES"
	cp platforms/blitz/licenses/LGPL-2.1.txt "$dir/licenses/LGPL-2.1.txt"
	for f in README.md zig-LICENSE musl-COPYRIGHT llvm-LICENSE.TXT; do cp "zig/boink/licenses/$f" "$dir/licenses/boink/"; done
	licenses "$dir/THIRD_PARTY_LICENSES.md"
	fix_stb "$dir/THIRD_PARTY_LICENSES.md"
	target_licenses "$dir"
	accesskit_licenses "$dir"
	small python3 -I scripts/app-notices.py --stage dvui "$dir" || exit 1
}

# target_licenses DIR: the sections of the targets besides Linux that the stage DIR holds (before the
# AccessKit crate list, which must be last).
target_licenses() {
	local dir=$1 out=$1/THIRD_PARTY_LICENSES.md tbd
	if [ -d "$dir/targets/x64mingw" ] || [ -d "$dir/headless/targets/x64mingw" ]; then
		cp zig/boink/licenses/mingw-w64-COPYING "$dir/licenses/boink/"
		{
			echo "## MinGW-w64 runtime and import libraries (targets/x64mingw: crt2.obj, libmingw32.lib and the import libraries of the Windows DLLs; ZPL-2.1, with parts in the public domain)"
			echo
			echo "Built by Zig from mingw-w64. The text is \`licenses/boink/mingw-w64-COPYING\`. \`zigc.lib\` and \`compiler_rt.lib\` are Zig's (above), \`unwind.lib\` is LLVM's libunwind (below)."
			echo
		} >> "$out"
	fi
	if [ -f "$dir/gpu.roc" ]; then
		{
			echo "## wgpu-native (gpu/TARGET/, the GPU library of an app that uses core GpuDevice; MIT or Apache-2.0)"
			echo
			echo "\`targets/TARGET/libhost-gpu.a\` loads it at run time; \`boink build\` puts it beside such an app. Every license text of the library and of its Rust crates is \`gpu/wgpu-native.md\`, which goes beside the program too."
			echo
		} >> "$out"
	fi
	if [ -d "$dir/targets/arm64mac" ] || [ -d "$dir/headless/targets/arm64mac" ]; then
		tbd=$(find "$dir" -path '*targets/arm64mac/*.tbd' | LC_ALL=C sort | head -1)
		{
			echo "## macOS stub libraries (targets/arm64mac/*.tbd)"
			echo
			echo "Link stubs generated by scripts/macos-stub-gen.py on a Mac, from the names that the static libraries reference. They hold install names and symbol names only; no Apple file is copied. Each stub starts with this header:"
			echo
			echo '```'
			if [ -n "$tbd" ]; then sed -n '2,/^tbd-version/{/^#/p}' "$tbd"; fi
			echo '```'
			echo
		} >> "$out"
	fi
}

# target_dir DIR/targets/T window|headless ARCH BUILD: the host of zig-out/dvui-release BUILD
# (empty, "aarch64-linux/" or "x86_64-windows/") and the C runtime of ARCH into the target
# directory, and in `libs` the archives of its link line (Windows: in `entry` the whole inputs
# list).
target_dir() {
	local dir=$1 flavor=$2 arch=$3 from=zig-out/dvui-release/$4 f
	for f in "$flavor/libhost.a" window/libSDL3.a; do
		[ "$flavor" = window ] || [ "$f" != window/libSDL3.a ] || continue
		[ -f "$from$f" ] || { echo "package-dvui: $from$f missing (zig build dvui-release -Ddvui, and -Ddvui-target=aarch64-linux-gnu for arm64, -Ddvui-target=x86_64-windows-gnu for x64mingw)" >&2; exit 1; }
	done
	mkdir -p "$dir"
	if [ "$4" = x86_64-windows/ ]; then
		cp "${from}$flavor/libhost.a" "$dir/"
		libs='"libhost.a", app,'
		if [ "$flavor" = window ]; then
			cp "${from}window/libSDL3.a" "$dir/"
			libs='"libhost.a", app, "libSDL3.a",'
			if has_accesskit "${from}window/libhost.a"; then
				[ -f "${from}window/libaccesskit.a" ] || { echo "package-dvui: the window host uses AccessKit but ${from}window/libaccesskit.a is missing" >&2; exit 1; }
				cp "${from}window/libaccesskit.a" "$dir/"
				libs='"libhost.a", app, "libSDL3.a", "libaccesskit.a",'
			fi
			mingw_files "$dir" $WIN_LIBS_WINDOW
		else
			mingw_files "$dir" $WIN_LIBS_HEADLESS
		fi
		entry="[\"crt2.obj\", $libs$mingw_inputs]"
		entry=${entry%,]}]
		chmod -R u+w "$dir"
		normalize "$dir"
		return
	fi
	crt_files "$dir" "$arch"
	libs='"libhost.a", app,'
	if [ "$flavor" = window ]; then
		cp "${from}window/libhost.a" "${from}window/libSDL3.a" "$dir/"
		libs='"libhost.a", app, "libSDL3.a",'
		# Accessibility: AccessKit's prebuilt library (44 MB, 7.6 MB without its debug
		# info) and the unwinder it needs. Linux arm64 has no such library.
		if has_accesskit "${from}window/libhost.a"; then
			[ "$arch" = x86_64 ] || { echo "package-dvui: AccessKit in the $arch host: there is no library for it (-Daccesskit=false)" >&2; exit 1; }
			[ -f "${from}window/libaccesskit.a" ] || { echo "package-dvui: the window host uses AccessKit but ${from}window/libaccesskit.a is missing" >&2; exit 1; }
			cp "${from}window/libaccesskit.a" "$dir/"
			unwind_lib "$dir"
			libs='"libhost.a", app, "libSDL3.a", "libaccesskit.a", "libunwind.a",'
		fi
	else
		cp "${from}headless/libhost.a" "$dir/"
	fi
	# No debug info, no build path in a member name, deterministic archives (RB1).
	chmod -R u+w "$dir"
	normalize "$dir"
}

# mac_dir DIR/targets/arm64mac window|headless: the files of $DVUI_MAC_TARGETS/FLAVOR (made and
# normalized on the Mac) into the target directory, and in `entry` the inputs list of
# $DVUI_MAC_TARGETS/FLAVOR.inputs. A listed file that is missing, and a file that is not listed, fail.
mac_dir() {
	local dir=$1 flavor=$2 from=${DVUI_MAC_TARGETS:-} f list=() n=0
	[ -n "$from" ] && [ -f "$from/$flavor.inputs" ] || { echo "package-dvui: arm64mac needs DVUI_MAC_TARGETS=DIR with DIR/$flavor.inputs (scripts/release-dvui.sh mac-targets DIR, on a Mac)" >&2; exit 1; }
	while IFS= read -r f; do list+=("$f"); done < "$from/$flavor.inputs"
	mkdir -p "$dir"
	entry=
	for f in "${list[@]}"; do
		if [ "$f" = app ]; then entry+="app, "; continue; fi
		[ -s "$from/$flavor/$f" ] || { echo "package-dvui: $from/$flavor/$f missing (listed in $flavor.inputs)" >&2; exit 1; }
		cp "$from/$flavor/$f" "$dir/"
		entry+="\"$f\", "
		n=$((n + 1))
	done
	[ "$n" = "$(find "$from/$flavor" -type f ! -name libhost-gpu.a | wc -l | tr -d ' ')" ] || { echo "package-dvui: $from/$flavor has a file that $flavor.inputs does not list" >&2; exit 1; }
	case $entry in *'"libhost.a", app, '*) ;; *) echo "package-dvui: $from/$flavor.inputs does not start with libhost.a and app" >&2; exit 1 ;; esac
	entry="[${entry%, }]"
}

# platform_dir DIR window|headless CORE [TARGET...]: a platform with the prebuilt hosts of
# release path B in DIR: the Roc modules, `core: "CORE"`, and targets/TARGET/ (x64glibc,
# arm64glibc, x64mingw, arm64mac; default x64glibc) with the host and the C runtime. Other targets of
# the source main.roc are left out.
platform_dir() {
	local dir=$1 flavor=$2 core=$3 t libs arch build entry mingw_inputs
	shift 3
	[ $# -gt 0 ] || set -- x64glibc
	case $flavor in window | headless) ;; *) echo "package-dvui: platform_dir: flavor $flavor (window or headless)" >&2; exit 2 ;; esac
	mkdir -p "$dir"
	cp platforms/dvui/*.roc "$dir/"
	replace "$dir/main.roc" 'core: "../../packages/core/main.roc"' "core: \"$core\""
	local entries=
	for t in "$@"; do
		case $t in
		x64glibc) arch=x86_64 build= ;;
		arm64glibc) arch=aarch64 build=aarch64-linux/ ;;
		x64mingw) arch=x86_64 build=x86_64-windows/ ;;
		arm64mac) arch=aarch64 build= ;;
		*) echo "package-dvui: platform_dir: target $t (x64glibc, arm64glibc, x64mingw or arm64mac)" >&2; exit 2 ;;
		esac
		if [ "$t" = arm64mac ]; then
			mac_dir "$dir/targets/$t" "$flavor"
		else
			target_dir "$dir/targets/$t" "$flavor" "$arch" "$build"
		fi
		if [ "$t" = x64mingw ] || [ "$t" = arm64mac ]; then
			entries+="		$t: {
			inputs: $entry,
		},
"
			continue
		fi
		entries+="		$t: {
			inputs: [\"crt1.o\", $libs \"libc_nonshared.a\", \"libm.so.6\", \"libpthread.so.0\", \"libdl.so.2\", \"libc.so.6\"],
		},
"
	done
	replace "$dir/main.roc" '		x64glibc: {
			inputs: [app],
			output: Archive,
		},
		arm64glibc: {
			inputs: [app],
			output: Archive,
		},
		x64mingw: {
			inputs: [app],
			output: Archive,
		},
		arm64mac: {
			inputs: [app],
			output: Archive,
		},
' "		# Release path B: a prebuilt host, so \`roc build\` makes the executable.
$entries"
}

# gpu_platform DIR TARGET...: the GPU host of an app that uses core GpuDevice, beside the window
# platform of DIR (same SDL3, AccessKit and C runtime files): gpu.roc, targets/T/libhost-gpu.a,
# gpu/T/ (wgpu-native, loaded at run time) and gpu/wgpu-native.md (its license list).
gpu_platform() {
	local dir=$1 t from lib host notices=
	shift
	[ -f "$dir/main.roc" ] || { echo "package-dvui: gpu: no window platform in $dir" >&2; exit 1; }
	for t in "$@"; do
		lib=libwgpu_native.so
		case $t in
		x64glibc) from=zig-out/dvui-release/window-gpu host=$from/libhost.a ;;
		arm64glibc) from=zig-out/dvui-release/aarch64-linux/window-gpu host=$from/libhost.a ;;
		x64mingw) from=zig-out/dvui-release/x86_64-windows/window-gpu host=$from/libhost.a lib=wgpu_native.dll ;;
		arm64mac) from=${DVUI_MAC_TARGETS:-}/gpu host=${DVUI_MAC_TARGETS:-}/window/libhost-gpu.a lib=libwgpu_native.dylib ;;
		*) echo "package-dvui: gpu: target $t" >&2; exit 2 ;;
		esac
		[ -f "$host" ] && [ -f "$from/$lib" ] || { echo "package-dvui: gpu: $host or $from/$lib missing (dvui-release -Ddvui -Dgpu; arm64mac: mac-targets)" >&2; exit 1; }
		# Each target's build has the license list (one text: it covers every Rust target).
		[ -s "$from/wgpu-native.md" ] || { echo "package-dvui: gpu: $from/wgpu-native.md missing (dvui-release -Ddvui -Dgpu; arm64mac: mac-targets)" >&2; exit 1; }
		notices=${notices:-$from/wgpu-native.md}
		[ -d "$dir/targets/$t" ] || { echo "package-dvui: gpu: the window platform has no target $t" >&2; exit 1; }
		cp "$host" "$dir/targets/$t/libhost-gpu.a"
		chmod u+w "$dir/targets/$t/libhost-gpu.a"
		# The Mac job normalized its archives.
		[ "$t" = arm64mac ] || normalize "$dir/targets/$t/libhost-gpu.a"
		mkdir -p "$dir/gpu/$t"
		cp "$from/$lib" "$dir/gpu/$t/$lib"
	done
	cp "$notices" "$dir/gpu/wgpu-native.md"
	python3 -I - "$dir" <<'EOF'
import sys
d = sys.argv[1]
s = open(d + "/main.roc").read()
if '"libhost.a"' not in s:
    sys.exit(f"{d}/main.roc: no libhost.a")
open(d + "/gpu.roc", "w").write(s.replace('"libhost.a"', '"libhost-gpu.a"'))
EOF
}

# The platform that `boink dev` builds a checkout's DVUI app on (zig/boink/src/dvuidev.zig).
dev_platform() {
	local target flags=() dir=zig-out/dvui-dev-platform
	case $(uname -m) in
	x86_64) target=x64glibc ;;
	aarch64) target=arm64glibc flags=(-Ddvui-target=aarch64-linux-gnu) ;;
	*) echo "package-dvui: dev-platform: Linux x86_64 or aarch64" >&2; exit 2 ;;
	esac
	echo "[package-dvui] zig build dvui-release -Ddvui (the first build takes some minutes)" >&2
	timeout "${CAP_TIMEOUT:-900}" "$zig" build dvui-release -Ddvui "${flags[@]}" >&2
	# Also where no user scope can be made (a container has systemd-run and no user bus).
	small() { timeout "${CAP_TIMEOUT:-900}" "$@"; }
	# Nothing is shipped, so the archives keep their debug info (stripping them needs Rust's LLVM).
	normalize() { :; }
	rm -rf "$dir"
	platform_dir "$dir" window ../../packages/core/main.roc "$target"
}

sdk() {
	local version=${1:-$(scripts/zon-version.sh)} out=${2:-dist/dvui-${1:-$(scripts/zon-version.sh)}}
	local name="boink-dvui-sdk-$version"
	local stage="$root/.tmp/dvui-release/$name"
	if [ -z "${SKIP_BUILD:-}" ]; then
		echo "[package-dvui] zig build dvui-release -Ddvui" >&2
		cap "$zig" build dvui-release -Ddvui >&2
	fi
	rm -rf "$stage"
	mkdir -p "$stage/boink" "$stage/boink-dvui" "$stage/examples"
	cp packages/core/*.roc "$stage/boink/"
	cp packages/dvui/*.roc "$stage/boink-dvui/"
	# CSS M2: the Tailwind preset, and the pinned Tailwind CLI's fetch script.
	cp packages/dvui/boink.css "$stage/boink-dvui/"
	mkdir -p "$stage/scripts"
	cp scripts/tailwind.sh "$stage/scripts/"
	replace "$stage/boink-dvui/main.roc" 'core: "../core/main.roc"' 'core: "../boink/main.roc"'
	platform_dir "$stage/boink-dvui-platform" window ../boink/main.roc
	platform_dir "$stage/boink-dvui-platform-headless" headless ../boink/main.roc
	# The examples, with headers pointing at the folders of the archive.
	for f in examples/dvui/*_l3/*.roc examples/dvui/*_l3/*.test.txt examples/dvui/*_l3/*.test.expected; do
		case $f in */pages_l3/* | */tailwind_l3/*) continue ;; esac
		[ -f "$f" ] && cp "$f" "$stage/examples/"
	done
	[ -d examples/dvui/widgets_l3/assets ] && cp -r examples/dvui/widgets_l3/assets "$stage/examples/"
	for f in "$stage"/examples/*.roc; do
		replace "$f" 'pf: platform "../../../platforms/dvui/main.roc"' 'pf: platform "../boink-dvui-platform/main.roc"'
		replace "$f" 'core: "../../../packages/core/main.roc"' 'core: "../boink/main.roc"'
		if grep -q 'dvui: "../../../packages/dvui/main.roc"' "$f"; then
			replace "$f" 'dvui: "../../../packages/dvui/main.roc"' 'dvui: "../boink-dvui/main.roc"'
		fi
	done
	# CSS M2: the Tailwind todos (examples/tailwind/: app.css, the generated tw.css, todos.roc).
	mkdir -p "$stage/examples/tailwind"
	cp examples/dvui/tailwind_l3/todos.roc examples/dvui/tailwind_l3/app.css examples/dvui/tailwind_l3/tw.css examples/dvui/tailwind_l3/todos.html "$stage/examples/tailwind/"
	replace "$stage/examples/tailwind/todos.roc" 'pf: platform "../../../platforms/dvui/main.roc"' 'pf: platform "../../boink-dvui-platform/main.roc"'
	replace "$stage/examples/tailwind/todos.roc" 'core: "../../../packages/core/main.roc"' 'core: "../../boink/main.roc"'
	replace "$stage/examples/tailwind/todos.roc" 'dvui: "../../../packages/dvui/main.roc"' 'dvui: "../../boink-dvui/main.roc"'
	replace "$stage/examples/tailwind/app.css" '@import "../../../packages/dvui/boink.css";' '@import "../../boink-dvui/boink.css";'
	license_files "$stage"
	cat > "$stage/README.md" <<EOF
# Boink desktop $version (x86_64 Linux, glibc 2.31 or newer)

    cd examples
    roc build counter.roc && ./counter          # a window
    roc build lines.roc && ./lines --boink-run    # tool mode (headless)

Roc: $(grep -o 'nightly-[0-9a-z-]*' platforms/dvui/main.roc | head -1). An app's header:

    app [Model, main] {
        pf: platform "<this folder>/boink-dvui-platform/main.roc",
        core: "<this folder>/boink/main.roc",
        dvui: "<this folder>/boink-dvui/main.roc",
    }

and one value, \`main = App.{ init!, view }\` (\`import core.App\`).

Tailwind (examples/tailwind/): \`tw.css\` is Tailwind's output, compiled into the app by
\`import "tw.css" as tw : Str\`. After a class change, regenerate it with the pinned
Tailwind CLI (downloaded on first use into tools/, SHA-256 checked), then build:

    scripts/tailwind.sh -i examples/tailwind/app.css -o examples/tailwind/tw.css
    cd examples/tailwind && roc build todos.roc && ./todos

\`boink-dvui-platform-headless\` is the same platform without the window (no SDL):
smaller executables for command-line tools and CI. Guide: docs/dvui/README.md of the
repository. Licenses of the code inside an executable: LICENSE, THIRD_PARTY_LICENSES.md,
THIRD_PARTY_NOTICES.md and licenses/ (ship them with it).
EOF
	mkdir -p "$out"
	out=$(cd "$out" && pwd)
	tar -C "$root/.tmp/dvui-release" -czf "$out/$name.tar.gz" "$name"
	echo "[package-dvui] $out/$name.tar.gz ($(du -h "$out/$name.tar.gz" | cut -f1))" >&2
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
	archive=$(sdk "$version" "$root/.tmp/dvui-release/dist")
	local dir="$root/.tmp/dvui-release/smoke.$$"
	rm -rf "$dir"
	mkdir -p "$dir"
	[ -n "${KEEP:-}" ] || trap 'rm -rf "$dir"' RETURN
	tar -C "$dir" -xzf "$archive"
	local top="$dir/boink-dvui-sdk-$version"
	local ex="$top/examples"
	local fails=0
	bad() { echo "[release-smoke] FAIL: $*"; fails=$((fails + 1)); }
	for app in stdio counter notes widgets; do
		if (cd "$ex" && cap "$roc" build $ROC_LOWER --no-cache --opt=speed "$app.roc" > "$dir/$app.build" 2>&1) && [ -x "$ex/$app" ]; then
			echo "[release-smoke] roc build $app.roc (path B, window host): $(du -h "$ex/$app" | cut -f1)"
		else
			bad "roc build $app.roc"
			tail -15 "$dir/$app.build"
		fi
	done
	# The headless flavor: lines.roc with its header moved to it.
	sed 's#"../boink-dvui-platform/main.roc"#"../boink-dvui-platform-headless/main.roc"#' "$ex/lines.roc" > "$ex/lines_headless.roc"
	if (cd "$ex" && cap "$roc" build $ROC_LOWER --no-cache --opt=speed lines_headless.roc > "$dir/lines.build" 2>&1) && [ -x "$ex/lines_headless" ]; then
		echo "[release-smoke] roc build lines.roc (path B, headless host): $(du -h "$ex/lines_headless" | cut -f1)"
	else
		bad "roc build lines_headless.roc"
		tail -15 "$dir/lines.build"
	fi
	if [ -x "$ex/stdio" ]; then
		got=$(printf 'one\ntwo\n' | BOINK_CHECK=1 BOINK_LOG=0 timeout 30 "$ex/stdio" --boink-run 2> "$dir/stdio.err")
		code=$?
		if [ $code -ne 0 ] || [ "$got" != "$(printf 'ONE\nTWO')" ] || ! grep -q 'exit check: code 0, live 0' "$dir/stdio.err"; then
			bad "stdio --boink-run: exit $code, output: $got"
			cat "$dir/stdio.err"
		else
			echo "[release-smoke] stdio --boink-run: output and exit check pass"
		fi
	fi
	if [ -x "$ex/lines_headless" ]; then
		BOINK_CHECK=1 BOINK_LOG=0 timeout 30 "$ex/lines_headless" --boink-run < /dev/null > "$dir/lines.out" 2> "$dir/lines.err"
		code=$?
		if [ $code -ne 0 ] || [ -s "$dir/lines.out" ]; then bad "lines (headless) with empty input: exit $code"; cat "$dir/lines.err"; else echo "[release-smoke] lines --boink-run (headless flavor, empty input): exit 0"; fi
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
		if SDL_VIDEO_DRIVER=x11 BOINK_LOG=0 BOINK_CHECK=1 timeout 60 "$ex/counter" --input "$dir/counter.in" > "$dir/counter.win" 2>&1 && grep -q 'exit check: code 0' "$dir/counter.win"; then
			echo "[release-smoke] counter in a window: a click, exit check"
		else
			bad "counter in a window"
			tail -8 "$dir/counter.win"
		fi
		printf 'type #text "abc"\nclick #copy\nuntil 3000 expect text #status "copied "\nclick #paste\nuntil 3000 expect attr #text value "abcabc"\nclose\n' > "$dir/notes.in"
		if SDL_VIDEO_DRIVER=x11 BOINK_LOG=0 BOINK_CHECK=1 timeout 60 "$ex/notes" --input "$dir/notes.in" > "$dir/notes.win" 2>&1 && grep -q 'exit check: code 0' "$dir/notes.win"; then
			echo "[release-smoke] notes in a window: Copy and Paste through the system clipboard"
		else
			bad "notes in a window (clipboard)"
			tail -12 "$dir/notes.win"
		fi
	fi
	# Wayland decorations (decor.zig): the prebuilt counter natively on Wayland with the
	# title bar the host draws where the compositor has no server-side decorations (forced
	# with BOINK_DECOR=app so it runs on any compositor): the bar drags, the edges resize,
	# its maximize works, its close ends the app. No libdecor or GTK is needed.
	if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -x "$ex/counter" ]; then
		printf 'expect decor app\nexpect hit 100 12 draggable\nexpect hit -2 -2 resize_bottom_right\nclick button#inc\nexpect text label "1"\ndecor maximize\nuntil 3000 expect maximized true\ndecor maximize\nuntil 3000 expect maximized false\ndecor close\nwait 3000\n' > "$dir/counter-wl.in"
		if BOINK_VIDEO=wayland BOINK_DECOR=app BOINK_LOG=0 BOINK_CHECK=1 timeout 60 "$ex/counter" --input "$dir/counter-wl.in" > "$dir/counter-wl.win" 2>&1 && grep -q 'exit check: code 0' "$dir/counter-wl.win"; then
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
		if (cd / && SDL_VIDEO_DRIVER=x11 BOINK_LOG=0 BOINK_CHECK=1 timeout 60 "$ex/widgets" --input "$dir/widgets.in") > "$dir/widgets.win" 2>&1 && grep -q 'exit check: code 0' "$dir/widgets.win" && png_has_color "$dir/widgets.png" 240 180 40 40; then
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
	local src=${1:?usage: package-dvui.sh app APP.roc [out_dir]} out=${2:-dist/apps}
	local name
	name=$(basename "$src" .roc)
	local stage="$root/.tmp/dvui-release/app-$name"
	if [ -z "${SKIP_BUILD:-}" ]; then
		cap "$zig" build dvui-release -Ddvui >&2
	fi
	rm -rf "$stage"
	mkdir -p "$stage/$name/bin" "$stage/$name/share/applications" "$stage/$name/share/icons"
	cap "$roc" build $ROC_LOWER --no-cache --target=x64glibc --opt=speed --output="$stage/$name.a" "$src" >&2
	local ak=()
	if has_accesskit zig-out/dvui-release/window/libhost.a; then ak=(zig-out/dvui-release/window/libaccesskit.a -lunwind); fi
	cap "$zig" cc -s -o "$stage/$name/bin/$name" zig-out/dvui-release/window/libhost.a "$stage/$name.a" zig-out/dvui-release/window/libSDL3.a "${ak[@]}" -lm -ldl -lpthread >&2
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
	accesskit_licenses "$stage/$name"
	mkdir -p "$out"
	out=$(cd "$out" && pwd)
	tar -C "$stage" -czf "$out/$name-x86_64-linux.tar.gz" "$name"
	echo "[package-dvui] $out/$name-x86_64-linux.tar.gz ($(du -h "$out/$name-x86_64-linux.tar.gz" | cut -f1)), binary $(du -h "$stage/$name/bin/$name" | cut -f1)" >&2
}

cmd=${1:-}
shift || true
case $cmd in
sdk) sdk "$@" ;;
smoke) smoke "$@" ;;
app) app "$@" ;;
dev-platform) dev_platform ;;
platform)
	[ $# -ge 3 ] || { echo "usage: package-dvui.sh platform DIR window|headless|gpu CORE [TARGET...]" >&2; exit 2; }
	# Default: both Linux architectures. release-dvui.sh names the release's targets; the SDK archive is x86_64 only.
	[ $# -gt 3 ] || set -- "$@" x64glibc arm64glibc
	if [ "$2" = gpu ]; then
		dir=$1
		shift 3
		gpu_platform "$dir" "$@"
	else
		platform_dir "$@"
	fi
	;;
license-files)
	[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: package-dvui.sh license-files DIR (an existing directory)" >&2; exit 2; }
	license_files "$1"
	;;
*)
	sed -n '2,47p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
	;;
esac
