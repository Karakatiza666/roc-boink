#!/usr/bin/env bash
# The platform glue: every committed roc_platform_abi file made again from its platform's
# main.roc with the pinned glue scripts of platforms/blitz/glue/ (from the Roc source at
# the compiler's commit). The Zig output is then formatted with the pinned zig fmt, so
# the committed files are formatted (ZIG overrides tools/zig/zig). The generator is the source of truth; a hand edit of a glue file
# is drift, and --check fails on it.
#
#   scripts/glue.sh [--check] [PLATFORM...]   PLATFORM: blitz, macos, web, dvui, plugin, android, ios (default: all)
#
# Without --check the glue files are written; with --check each is compared with the
# generator's output (diff -u) and the run fails when one is stale. Used by
# scripts/blitz.sh glue and by the ci step `glue` (scripts/ci.sh). The Android and iOS glue must
# also be the macOS glue byte for byte: both platforms reuse the macOS engine adapter (A3, A4).
# iOS commits no glue file: its engine compiles the macOS one, so `ios` only compares.
# Runs under bash 3.2 and BSD tools (macOS) as under Linux.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
ZIG=${ZIG:-tools/zig/zig}
mkdir -p "$ROOT/.tmp/tmp"
export TMPDIR=$ROOT/.tmp/tmp
GLUE=platforms/blitz/glue
OUT=$ROOT/.tmp/glue

# PLATFORM GLUE-SCRIPT FILE: the committed FILE is the output of GLUE-SCRIPT on
# platforms/PLATFORM/main.roc.
TABLE="blitz ZigGlue.roc platforms/blitz/engine/roc_platform_abi.zig
blitz RustGlue.roc platforms/blitz/host/src/roc_platform_abi.rs
macos ZigGlue.roc platforms/macos/engine/roc_platform_abi.zig
web ZigGlue.roc platforms/web/host/roc_platform_abi.zig
dvui ZigGlue.roc platforms/dvui/host/roc_platform_abi.zig
plugin ZigGlue.roc platforms/plugin/host/roc_platform_abi.zig
android ZigGlue.roc platforms/android/engine/roc_platform_abi.zig
ios ZigGlue.roc platforms/macos/engine/roc_platform_abi.zig"

CHECK=0
if [ "${1:-}" = --check ]; then CHECK=1; shift; fi
WANT=" ${*:-blitz macos web dvui plugin android ios} "
for p in $WANT; do
	case $p in blitz | macos | web | dvui | plugin | android | ios) ;; *) echo "glue: unknown platform $p (blitz, macos, web, dvui, plugin, android, ios)" >&2; exit 2 ;; esac
done

STALE=0
while read -r pf script file; do
	case $WANT in *" $pf "*) ;; *) continue ;; esac
	dir=$OUT/$pf-${script%.roc}
	rm -rf "$dir"
	mkdir -p "$dir"
	"$ROC" glue "$GLUE/$script" "$dir" "platforms/$pf/main.roc" < /dev/null > "$dir.log" 2>&1 || { cat "$dir.log"; exit 1; }
	got=$dir/$(basename "$file")
	[ -f "$got" ] || { cat "$dir.log"; echo "glue: $script wrote no $(basename "$file") for $pf"; exit 1; }
	case $got in *.zig) "$ZIG" fmt "$got" > /dev/null ;; esac
	# iOS has no committed glue: compared below, never written.
	[ "$pf" = ios ] && continue
	if [ $CHECK -eq 1 ]; then
		if diff -u "$file" "$got"; then
			echo "glue: $file up to date"
		else
			echo "glue: $file is stale; run scripts/glue.sh $pf"
			STALE=1
		fi
	else
		cp "$got" "$file"
		echo "glue: wrote $file"
	fi
done <<EOF
$TABLE
EOF
# The Android ABI is the macOS adapter's: the same generator output for both main.roc files.
case $WANT in *" android "*)
	a=$OUT/android-ZigGlue/roc_platform_abi.zig m=platforms/macos/engine/roc_platform_abi.zig
	if ! diff -u "$m" "$a" > "$OUT/android-macos.diff"; then
		head -40 "$OUT/android-macos.diff"
		echo "glue: the Android glue is not the macOS glue ($m): platforms/android/main.roc or Host.roc has another ABI"
		STALE=1
	fi
	;;
esac
# The iOS engine is the macOS adapter built for iOS: platforms/ios/main.roc has its ABI.
case $WANT in *" ios "*)
	m=platforms/macos/engine/roc_platform_abi.zig
	if ! diff -u "$m" "$OUT/ios-ZigGlue/roc_platform_abi.zig" > "$OUT/ios-macos.diff"; then
		head -40 "$OUT/ios-macos.diff"
		echo "glue: the iOS glue is not the macOS glue ($m): platforms/ios/main.roc or Host.roc has another ABI"
		STALE=1
	else
		echo "glue: the iOS glue is the macOS glue"
	fi
	;;
esac
exit $STALE
