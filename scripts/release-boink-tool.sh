#!/usr/bin/env bash
# boink as a Talon tool (TL1): `tln tool install Karakatiza666/roc-boink/boink@VERSION`.
#
# | Bundle          | Kind     | From                        | Holds                                     |
# |-----------------|----------|-----------------------------|-------------------------------------------|
# | roc-boink-tool  | platform | platforms/boink-tool        | main.roc, targets/<target>/libhost.a (boink with Zig's start code), LICENSE, THIRD_PARTY_NOTICES.md |
# | boink           | app      | platforms/boink-tool/app    | main.roc (names roc-boink-tool by its release URL, and the `roc:` pin), LICENSE |
#
# Talon takes the one asset `boink-<hash>.tar.zst` of the release, runs `roc build --opt` of
# its main.roc and installs the executable as `boink`.
#
# TARGETS is a list of Roc targets (default: every target of platforms/boink-tool/main.roc). It
# must equal the targets of main.roc: each one's host (platforms/boink-tool/targets/<target>/
# libhost.a, `tools/zig/zig build boink-tool-host-<target>`) goes into the platform bundle, and
# a target that main.roc names with no host would fail on a user's machine.
#
# As a script (from any directory):
#   scripts/release-boink-tool.sh [version] [base_url] [out_dir] [targets]   (an empty argument: the default)
# with the defaults of scripts/release.sh (0.0.1, the GitHub release URL, dist/<version>).
#
# As a function: source scripts/release-lib.sh and this file, then
# `release_boink_tool VERSION BASE [TARGETS]`.
# It uses the caller's `stage`, `new`, `home`, `die` and the local server of `new` (serve_dir).

# release_boink_tool VERSION BASE [TARGETS]: stage and bundle roc-boink-tool, then the app boink, whose
# main.roc names the platform's release URL (BASE/<file>).
release_boink_tool() {
  local version=$1 base=${2%/} pf app t targets want nightly
  mkdir -p "$stage/roc-boink-tool"
  cp platforms/boink-tool/main.roc "$stage/roc-boink-tool/"
  targets=$(sed -n '/^\ttargets: {/,/^\t}/s/^\t\t\([a-z0-9]*\): {$/\1/p' platforms/boink-tool/main.roc)
  [ -n "$targets" ] || die "platforms/boink-tool/main.roc names no target"
  want=${3:-$targets}
  [ "$(printf '%s\n' $want | LC_ALL=C sort -u)" = "$(printf '%s\n' $targets | LC_ALL=C sort -u)" ] \
    || die "the targets ($(echo $want)) are not the targets of platforms/boink-tool/main.roc ($(echo $targets))"
  for t in $targets; do
    [ -f "platforms/boink-tool/targets/$t/libhost.a" ] || die "platforms/boink-tool/targets/$t/libhost.a is missing: run tools/zig/zig build boink-tool-host-$t"
    mkdir -p "$stage/roc-boink-tool/targets/$t"
    cp "platforms/boink-tool/targets/$t/libhost.a" "$stage/roc-boink-tool/targets/$t/"
  done
  # The host is boink with no C library: the notices of the boink archives (release-tools.sh).
  notices "$stage/roc-boink-tool" --only "Zig standard library and compiler_rt" "musl" "LLVM compiler-rt"
  pf=$(bundle roc-boink-tool)
  fetch "$home" "$stage" "$pf" platform || die "cannot fetch $pf from the local server"

  nightly=$(sed -n 's/^\t\troc: "\(nightly-[^"]*\)",$/\1/p' platforms/boink-tool/main.roc)
  [ -n "$nightly" ] || die "platforms/boink-tool/main.roc has no roc: pin"
  mkdir -p "$stage/boink"
  cp platforms/boink-tool/app/main.roc "$stage/boink/"
  cp LICENSE "$stage/boink/"
  replace "$stage/boink/main.roc" 'app [main!] { pf: platform "../main.roc" }' \
    "app [main!] {
	pf: platform \"$base/$pf\",
	roc: \"$nightly\",
}"
  app=$(bundle boink)
  echo "$pf $app"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  . "$(dirname "$0")/roc-env.sh"
  set -euo pipefail
  shopt -s inherit_errexit
  cd "$(dirname "$0")/.."
  root=$(pwd)
  version=${1:-0.0.1}
  base=${2:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
  base=${base%/}
  out=${3:-dist/$version}
  targets=${4:-}
  roc=${ROC:-tools/roc/roc}
  roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
  export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
  mkdir -p "$TMPDIR" .tmp/release
  . scripts/release-lib.sh
  die() { echo "release-boink-tool.sh: $*" >&2; exit 1; }
  [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $version is not MAJOR.MINOR.PATCH"
  stage=$(mktemp -d "$root/.tmp/release/boink-tool-$version.XXXXXX")
  serve_pid=
  trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true; rm -rf "$stage"' EXIT
  trap 'exit 143' TERM
  new="$stage/out"
  home="$stage/home"
  mkdir -p "$new" "$out"
  new_home "$home"
  serve_dir "$new" "$stage"
  release_boink_tool "$version" "$base" "$targets" >"$stage/names"
  for f in "$new"/*; do cp "$f" "$out/"; done
  echo "The boink tool bundles of $version in $out:" >&2
  cat "$stage/names"
fi
