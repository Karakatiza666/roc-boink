#!/usr/bin/env bash
# The platform glue: every committed roc_platform_abi file made again from its platform's
# main.roc with the pinned glue scripts of platforms/desktop/glue/ (from the Roc source at
# the compiler's commit). The generator is the source of truth; a hand edit of a glue file
# is drift, and --check fails on it.
#
#   scripts/glue.sh [--check] [PLATFORM...]   PLATFORM: desktop, macos, web, dvui (default: all)
#
# Without --check the glue files are written; with --check each is compared with the
# generator's output (diff -u) and the run fails when one is stale. Used by
# scripts/desktop.sh glue and by the ci step `glue` (scripts/ci.sh).
# Runs under bash 3.2 and BSD tools (macOS) as under Linux.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
mkdir -p "$ROOT/.tmp/tmp"
export TMPDIR=$ROOT/.tmp/tmp
GLUE=platforms/desktop/glue
OUT=$ROOT/.tmp/glue

# PLATFORM GLUE-SCRIPT FILE: the committed FILE is the output of GLUE-SCRIPT on
# platforms/PLATFORM/main.roc.
TABLE="desktop ZigGlue.roc platforms/desktop/engine/roc_platform_abi.zig
desktop RustGlue.roc platforms/desktop/host/src/roc_platform_abi.rs
macos ZigGlue.roc platforms/macos/engine/roc_platform_abi.zig
web ZigGlue.roc platforms/web/host/roc_platform_abi.zig
dvui ZigGlue.roc platforms/dvui/host/roc_platform_abi.zig"

CHECK=0
if [ "${1:-}" = --check ]; then CHECK=1; shift; fi
WANT=" ${*:-desktop macos web dvui} "
for p in $WANT; do
	case $p in desktop | macos | web | dvui) ;; *) echo "glue: unknown platform $p (desktop, macos, web, dvui)" >&2; exit 2 ;; esac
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
exit $STALE
