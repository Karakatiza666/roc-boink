#!/usr/bin/env bash
# The plugin runner of each target, linked on Linux (docs/design/plugin-hosts-design.md 7.1):
# `roc build --target=<t>` of the Build.roc of examples/plugin and examples/docs_md (markdown,
# with float code) for each target of platforms/plugin/main.roc, then the file format of each
# runner. With boink, also the export program of an app for each target (`boink build --export`,
# platforms/web/export.roc), with the same checks. It runs no program. The hosts must be built
# (`zig build plugin-host export-host`); the targets of main.roc are the enabled rows of
# zig/boink/src/roc_target.zig (roc_target_mutants.py).
#
#   scripts/plugin-cross.sh <roc> [boink]         from the repo root; zig build plugin-cross
#   scripts/plugin-cross.sh --check <target> <file>   the format check of one file
#
# | Target               | The program                                                     |
# |----------------------|-----------------------------------------------------------------|
# | x64musl, arm64musl   | a static PIE: ELF64 of the machine, no PT_INTERP                |
# | x64mac               | a Mach-O executable of x86_64: LC_MAIN, libSystem the only dylib |
# | arm64mac             | as x64mac, of arm64, with a valid ad-hoc signature              |
# | x64win               | a PE32+ of x86_64 that imports kernel32.dll only                |
set -u
here=$(cd "$(dirname "$0")" && pwd)

# format FILE TARGET: exit 1 with the reason when FILE is not a runner of TARGET.
format() {
	python3 -I - "$1" "$2" <<'PY' || return 1
import struct, sys
path, target = sys.argv[1:]
d = open(path, "rb").read()

def need(ok, what):
    if not ok:
        sys.exit(f"{path}: not a runner of {target}: {what}")

if target in ("x64musl", "arm64musl"):
    need(d[:6] == b"\x7fELF\x02\x01", "not a little-endian ELF64")
    kind, machine = struct.unpack_from("<HH", d, 16)
    need(machine == {"x64musl": 62, "arm64musl": 183}[target], f"ELF machine {machine}")
    need(kind == 3, f"ELF type {kind}, not a PIE")
    phoff = struct.unpack_from("<Q", d, 32)[0]
    size, count = struct.unpack_from("<HH", d, 54)
    types = [struct.unpack_from("<I", d, phoff + i * size)[0] for i in range(count)]
    need(3 not in types, "it has PT_INTERP, so it is not static")
elif target in ("x64mac", "arm64mac"):
    need(len(d) >= 32 and struct.unpack_from("<I", d, 0)[0] == 0xFEEDFACF, "not a thin 64-bit Mach-O")
    cpu, kind = struct.unpack_from("<I", d, 4)[0], struct.unpack_from("<I", d, 12)[0]
    need(cpu == {"x64mac": 0x01000007, "arm64mac": 0x0100000C}[target], f"cputype {cpu:#x}")
    need(kind == 2, f"filetype {kind}, not MH_EXECUTE")
    # The load commands: LC_MAIN (Zig's start code exports `main`), and libSystem the only dylib.
    ncmds, at, dylibs, cmds = struct.unpack_from("<I", d, 16)[0], 32, [], set()
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", d, at)
        cmds.add(cmd)
        if cmd in (0xC, 0x80000018):  # LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB
            off = struct.unpack_from("<I", d, at + 8)[0]
            dylibs.append(d[at + off:at + size].split(b"\0")[0].decode())
        at += size
    need(0x80000028 in cmds, "no LC_MAIN")
    need(dylibs == ["/usr/lib/libSystem.B.dylib"], f"dylibs {dylibs}, not libSystem only")
elif target == "x64win":
    need(d[:2] == b"MZ", "not a PE file")
    pe = struct.unpack_from("<I", d, 0x3C)[0]
    need(d[pe:pe + 4] == b"PE\0\0", "not a PE file")
    machine = struct.unpack_from("<H", d, pe + 4)[0]
    need(machine == 0x8664, f"PE machine {machine:#x}")
else:
    sys.exit(f"plugin-cross: no format check for the target {target}")
PY
	case $2 in
	arm64mac) python3 -I "$here/macho-adhoc-check.py" "$1" || return 1 ;;
	x64win) python3 -I "$here/pe-imports.py" "$1" kernel32.dll || return 1 ;;
	esac
}

if [ "${1:-}" = --check ]; then
	format "$3" "$2"
	exit
fi

roc=${1:?usage: scripts/plugin-cross.sh <roc> [boink]}
boink=${2:-}
targets=$(sed -n '/^\ttargets: {/,/^\t}/s/^\t\t\([a-z0-9]*\): {$/\1/p' platforms/plugin/main.roc)
[ -n "$targets" ] || { echo "plugin-cross: platforms/plugin/main.roc names no target"; exit 1; }
out=build/plugin-cross
rm -rf "$out"
fail=0
for t in $targets; do
	exe=runner
	[ "$t" != x64win ] || exe=runner.exe
	for app in plugin docs_md; do
		# The opt level of boink (runner.zig runnerOpt): dev for plugins/markdown-mermaid.
		opt=speed
		! grep -q 'markdown-mermaid/main.roc' "examples/$app/Build.roc" || opt=dev
		dir=$out/$t/$app
		mkdir -p "$dir"
		if ! timeout 300 "$roc" build --specialize=yes --opt="$opt" --target="$t" --output="$dir/$exe" "examples/$app/Build.roc" > "$dir/build.log" 2>&1; then
			echo "plugin-cross: $t $app: roc build failed"
			sed 's/^/    /' "$dir/build.log"
			fail=1
		elif ! format "$dir/$exe" "$t"; then
			fail=1
		else
			echo "plugin-cross: $t $app ok ($(wc -c < "$dir/$exe") bytes, --opt=$opt)"
		fi
	done
	[ -n "$boink" ] || continue
	# The export program, at the opt level of boink (main.zig startExport).
	name=export
	[ "$t" != x64win ] || name=export.exe
	dir=$out/$t/export
	mkdir -p "$dir"
	if ! timeout 300 "$boink" build --export --roc="$roc" --opt=dev --target="$t" --output="$dir/$name" tests/boink/export_build/plain/app.roc > "$dir/build.log" 2>&1 || [ ! -f "$dir/$name" ]; then
		echo "plugin-cross: $t export: boink build --export failed"
		sed 's/^/    /' "$dir/build.log"
		fail=1
	elif ! format "$dir/$name" "$t"; then
		fail=1
	else
		echo "plugin-cross: $t export ok ($(wc -c < "$dir/$name") bytes)"
	fi
done
exit $fail
