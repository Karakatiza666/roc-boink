#!/usr/bin/env bash
# scripts/talon-lib.sh: the tln version guard (talon_version_ok), the pinned sha256 (talon_pin, talon_verify),
# and the guard of boink_tool_check with a fake tln (no real tln needed). Run from the repo root:
#   bash tests/release/talon_lib_test.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$(pwd)
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
w=$root/.tmp/talon-lib-test
rm -rf "$w"; mkdir -p "$w" "$TMPDIR"
. scripts/talon-lib.sh
die() { echo "talon_lib_test: $*" >&2; exit 1; }
ok() { echo "[talon-lib-test] ok: $*"; }

# talon_version_ok: semantic compare.
for t in "tln 0.0.5" "tln 0.0.10" "tln 0.1.0" "tln 1.0.0" "tln 0.0.5-rc1" "tln v0.0.5 (abc)"; do
  talon_version_ok "$t" 0.0.5 || die "'$t' must pass the guard"
done
for t in "tln 0.0.4" "tln 0.0.0" "tln 0.0.04" "" "tln unknown" "tln 0.0"; do
  ! talon_version_ok "$t" 0.0.5 || die "'$t' must fail the guard"
done
ok "talon_version_ok compares versions as numbers (0.0.10 is later than 0.0.5; 0.0.4 and unparsable text fail)"

# talon_pin and talon_verify.
printf 'tln\n' > "$w/tln"
good=$(_talon_sha256 "$w/tln"); other=$(printf x | sha256sum | cut -d' ' -f1)
printf '%s  tln-x64musl\n' "$good" > "$w/sums-right"
printf '%s  tln-x64musl\n' "$other" > "$w/sums-wrong"
printf 'v9 tln-x64musl %s\n' "$good" > "$w/pins-right"
printf 'v9 tln-x64musl %s\n' "$other" > "$w/pins-wrong"
printf 'v9 tln-x64musl TODO-v9\n' > "$w/pins-todo"
tv() { TALON_PINS=$2 talon_verify "$w/tln" tln-x64musl v9 "$1" 2> "$w/err"; }
tv "$w/sums-right" "$w/pins-right" || die "the right sums line and pin must pass"
for c in "sums-wrong pins-right" "sums-right pins-wrong" "sums-right pins-todo" "sums-right /dev/null" "/dev/null pins-right"; do
  set -- $c
  a=$w/$1; b=$w/$2; [ "$2" != /dev/null ] || b=/dev/null; [ "$1" != /dev/null ] || a=/dev/null
  ! tv "$a" "$b" || die "'$c' must fail"
done
ok "talon_verify passes only when sha256sums.txt and the pin both match; a wrong line, a wrong pin, a placeholder, no pin and no line fail"
tv "$w/sums-wrong" "$w/pins-right" || grep -q "got $good, sha256sums.txt $other, pin $good" "$w/err" || die "a mismatch must name both hashes: $(cat "$w/err")"
TALON_PINS=$w/pins-todo talon_pin v9 tln-x64musl 2> "$w/err" || grep -q 'no pinned sha256 for tln-x64musl of v9 in scripts/talon-pins.txt' "$w/err" || die "the placeholder message: $(cat "$w/err")"
ok "the messages name both hashes and the missing pin"

# The repository's pins: each line is for one of the five assets, and the file has all five of one version.
for a in tln-x64musl tln-arm64musl tln-x64mac tln-arm64mac tln-x64win.exe; do
  [ "$(awk -v a="$a" '$1 !~ /^#/ && $2 == a' scripts/talon-pins.txt | wc -l)" = 1 ] || die "scripts/talon-pins.txt needs exactly one line for $a"
done
ok "scripts/talon-pins.txt has one line for each of the five tln assets"

# The guard of boink_tool_check: a fake tln. It must fail at the guard, before the bundles are read.
(
  . scripts/release-boink-tool.sh
  die() { echo "$*" >&2; exit 1; }
  for v in 0.0.4 0.0.3; do
    printf '#!/bin/sh\necho "tln %s"\n' "$v" > "$w/tln-$v"; chmod +x "$w/tln-$v"
    if (TLN=$w/tln-$v boink_tool_check "$w/none" 0.0.0 "$w/work") 2> "$w/guard.err" > /dev/null || ! grep -q "tln (tln $v) is older than 0.0.5" "$w/guard.err"; then
      cat "$w/guard.err" >&2; die "tln $v must fail the guard"
    fi
  done
  grep -qF 'it gives roc \\?\ cache paths on Windows); set TLN to a tln 0.0.5 or later' "$w/guard.err" || die "the guard message: $(cat "$w/guard.err")"
  for v in 0.0.5 0.1.0; do
    printf '#!/bin/sh\necho "tln %s"\n' "$v" > "$w/tln-$v"; chmod +x "$w/tln-$v"
    (TLN=$w/tln-$v boink_tool_check "$w/none" 0.0.0 "$w/work") 2> "$w/pass.err" > /dev/null || true
    ! grep -q 'is older than' "$w/pass.err" || die "tln $v must pass the guard"
    grep -q 'roc-boink-tool bundles, not 1' "$w/pass.err" || die "tln $v must go on to the bundle check: $(cat "$w/pass.err")"
  done
) || exit 1
ok "boink_tool_check fails at the guard for tln 0.0.4 and 0.0.3, and goes on for tln 0.0.5 and 0.1.0"
rm -rf "$w"
