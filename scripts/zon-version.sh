#!/usr/bin/env bash
# Prints the release version: `.version` of build.zig.zon at the repo root, the one place of it
# (VB1). The release scripts take their default version from here: v=$(scripts/zon-version.sh)
# from the repo root, or "$(dirname "$0")/zon-version.sh".
set -eu
v=$(sed -n 's/^ *\.version = "\([0-9]*\.[0-9]*\.[0-9]*\)",$/\1/p' "$(dirname "$0")/../build.zig.zon")
[ -n "$v" ] || { echo "zon-version.sh: no MAJOR.MINOR.PATCH .version in build.zig.zon" >&2; exit 1; }
echo "$v"
