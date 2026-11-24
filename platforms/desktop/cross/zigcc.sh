#!/bin/sh
# Zig as the C compiler and linker of a cross build (milestone M7, docs/gpu/blitz-design.md
# 12): `scripts/desktop.sh cross` links this script as <rust target>-cc and -ar next to it
# in .tmp/desktop/cross/bin and points cargo and cc-rs at them (CC_<target>,
# CARGO_TARGET_<TARGET>_LINKER). The Zig target comes from the name it was called by.
# Arguments Zig does not take from rustc or cc-rs (their own target spellings, macOS -arch,
# the gcc runtime libraries Zig replaces with compiler-rt and libunwind) are dropped.
#
# BOINK_ZIG: the Zig binary (default: the repository's tools/zig/zig).
# BOINK_ZIGCC_LOG: append each call's final command line to this file.
here=$(cd "$(dirname "$0")" && pwd)
name=$(basename "$0")
zig=${BOINK_ZIG:-$(cd "$here/../../../.." 2> /dev/null && pwd)/tools/zig/zig}
[ -x "$zig" ] || zig=${BOINK_ZIG:-zig}
case $name in
x86_64-pc-windows-gnullvm-*) t=x86_64-windows-gnu ;;
aarch64-pc-windows-gnullvm-*) t=aarch64-windows-gnu ;;
x86_64-pc-windows-gnu-*) t=x86_64-windows-gnu ;;
aarch64-apple-darwin-*) t=aarch64-macos.11.0 ;;
x86_64-apple-darwin-*) t=x86_64-macos.11.0 ;;
aarch64-unknown-linux-gnu-*) t=aarch64-linux-gnu.2.31 ;;
x86_64-unknown-linux-gnu-*) t=x86_64-linux-gnu.2.31 ;;
*) echo "zigcc.sh: no Zig target for $name" >&2; exit 2 ;;
esac
case $name in
*-ar) exec "$zig" ar "$@" ;;
*-ranlib) exec "$zig" ranlib "$@" ;;
esac
skip=0
for a in "$@"; do
	shift
	if [ $skip -eq 1 ]; then skip=0; continue; fi
	case $a in
	--target=* | -mmacosx-version-min=* | -mmacos-version-min=* | --unwindlib=*) continue ;;
	-target | -arch) skip=1; continue ;;
	# The gcc runtime and mingw's libgcc: compiler-rt and libunwind come with Zig.
	-lgcc | -lgcc_s | -lgcc_eh | -l:libpthread.a | -lpthread) case $t in *windows*) continue ;; esac ;;
	-Wl,--disable-auto-image-base | -Wl,--enable-auto-image-base | -Wl,--fix-cortex-a53-843419) continue ;;
	-B*/gcc-ld | -fuse-ld=lld) continue ;;
	# Rust's std names libraries Zig has under other names (UCRT stands for msvcrt).
	-lmsvcrt) case $t in *windows*) continue ;; esac ;;
	-lsynchronization) case $t in *windows*) a=-lapi-ms-win-core-synch-l1-2-0 ;; esac ;;
	-liconv) case $t in *macos*) continue ;; esac ;;
	esac
	set -- "$@" "$a"
done
# Rust's gnullvm std unwinds with LLVM's libunwind (rustc's --unwindlib is not Zig's).
case $t in *windows*) case " $* " in *" -o "*) set -- "$@" -lunwind ;; esac ;; esac
[ -n "${BOINK_ZIGCC_LOG:-}" ] && echo "$zig cc -target $t $*" >> "$BOINK_ZIGCC_LOG"
exec "$zig" cc -target "$t" "$@"
