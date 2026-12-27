#!/usr/bin/env bash
# The import libraries of the boink tool platform's x64win target (TL1).
#
# roc links an x64win app with lld-link `/nodefaultlib` (the MSVC ABI), so the platform ships
# every import library its host needs, beside libhost.a. boink links no C library: it calls
# kernel32.dll and ntdll.dll only. This script makes kernel32.lib and ntdll.lib from the
# mingw-w64 .def files that the pinned Zig ships, with Zig's own tools:
#   1. `zig cc -E` expands the x86_64 macros of <name>.def.in (lib/libc/mingw/def-include);
#   2. `zig dlltool -m i386:x86-64` makes the import library from the .def file.
#
#   scripts/boink-tool-win-libs.sh [out_dir [lib...]]
#
# out_dir is platforms/boink-tool/targets/x64win when not given; the libraries are kernel32
# and ntdll when none is named. The plugin platform's host needs kernel32 only (build.zig
# plugin-host).
set -euo pipefail
cd "$(dirname "$0")/.."
zig=${ZIG:-tools/zig/zig}
out=${1:-platforms/boink-tool/targets/x64win}
shift || true
libs=("$@")
[ ${#libs[@]} -gt 0 ] || libs=(kernel32 ntdll)
mingw=$(dirname "$zig")/lib/libc/mingw
export TMPDIR=${TMPDIR:-$PWD/.tmp/tmp}
mkdir -p "$TMPDIR" "$out"
work=$(mktemp -d "$TMPDIR/win-libs.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
for lib in "${libs[@]}"; do
  "$zig" cc -E -P -Wno-extra-tokens -x c -target x86_64-windows-gnu -I "$mingw/def-include" \
    "$mingw/lib-common/$lib.def.in" -o "$work/$lib.def"
  "$zig" dlltool -m i386:x86-64 -d "$work/$lib.def" -l "$out/$lib.lib"
  echo "$out/$lib.lib: $(wc -c <"$out/$lib.lib") B"
done
