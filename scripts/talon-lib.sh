#!/usr/bin/env bash
# Talon helpers (source this file): the pinned sha256 of a tln download, and the tln version guard.
# Works in bash on Linux, macOS (no sha256sum: shasum) and Git Bash on Windows.
#
#   talon_pin VERSION ASSET            prints the pinned sha256 of ASSET of VERSION (scripts/talon-pins.txt,
#                                      or the file named by TALON_PINS); fails when it is missing or a placeholder
#   talon_verify FILE ASSET VERSION SUMS
#                                      FILE is ASSET of VERSION when its sha256 is BOTH the line of ASSET in SUMS
#                                      (the release's sha256sums.txt) AND the pin; a mismatch names both hashes
#   talon_version_ok TEXT MIN          TEXT is the output of `tln --version` (`tln 0.0.5`); true when its version is MIN or later
_talon_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

_talon_sha256() { if command -v sha256sum > /dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

talon_pin() {
  local pins=${TALON_PINS:-$_talon_dir/talon-pins.txt} pin
  pin=$(awk -v v="$1" -v a="$2" '$1 !~ /^#/ && $1 == v && $2 == a {print $3}' "$pins" 2> /dev/null | head -1)
  if ! [[ $pin =~ ^[0-9a-f]{64}$ ]]; then
    echo "no pinned sha256 for $2 of $1 in scripts/talon-pins.txt (${pin:-no line})" >&2
    return 1
  fi
  echo "$pin"
}

talon_verify() {
  local file=$1 asset=$2 version=$3 sums=$4 pin want got
  pin=$(talon_pin "$version" "$asset") || return 1
  want=$(awk -v n="$asset" '$2 == n || $2 == "*" n {print $1}' "$sums" | head -1)
  got=$(_talon_sha256 "$file")
  if [ -z "$want" ]; then
    echo "$asset of $version: no line in the release's sha256sums.txt (got $got, pin $pin)" >&2
    return 1
  fi
  if [ "$got" != "$want" ] || [ "$got" != "$pin" ]; then
    echo "$asset of $version: sha256 mismatch: got $got, sha256sums.txt $want, pin $pin" >&2
    return 1
  fi
  echo "$asset of $version: sha256 $got matches sha256sums.txt and the pin" >&2
}

talon_version_ok() {
  local v a b c i
  v=$(printf '%s\n' "$1" | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -1) || true
  [ -n "$v" ] || return 1
  IFS=. read -r a b c <<< "$v"
  local -a have=("$a" "$b" "$c")
  IFS=. read -r a b c <<< "$2"
  local -a min=("$a" "$b" "$c")
  for i in 0 1 2; do
    [ $((10#${have[i]})) -gt $((10#${min[i]})) ] && return 0
    [ $((10#${have[i]})) -lt $((10#${min[i]})) ] && return 1
  done
  return 0
}
