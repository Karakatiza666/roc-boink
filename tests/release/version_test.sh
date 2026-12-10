#!/usr/bin/env bash
# The default release version (VB1): `zig build release` with no -Dversion bundles the version of
# build.zig.zon, the one place of it. Usage: tests/release/version_test.sh RELEASE_DIR (the
# -Drelease-out of a `zig build release` run without -Dversion). RELEASE_DIR/manifest.json must
# name the version of build.zig.zon, and the URLs of urls.txt must hold it.
set -u
root=$(cd "$(dirname "$0")/../.." && pwd)
dir=${1:?usage: version_test.sh RELEASE_DIR}
# No script falls back to a literal release version (scripts/zon-version.sh is the default); the
# 0.0.0 test fixtures and 0.0.0-smoke are not release versions.
lit=$(grep -nE ':-[0-9]+\.[0-9]+\.[0-9]+([^-0-9.]|$)|dist/[0-9]+\.[0-9]+\.[0-9]+|-Dversion=[0-9]|release-dvui\.sh [0-9]' "$root"/scripts/*.sh) || true
[ -z "$lit" ] || { printf '%s\n' "$lit" >&2; echo "[version-test] FAIL: a script has a literal release version above" >&2; exit 1; }
want=$(sed -n 's/^ *\.version = "\([0-9.]*\)",$/\1/p' "$root/build.zig.zon")
[[ $want =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "[version-test] FAIL: no version in build.zig.zon" >&2; exit 1; }
got=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$dir/manifest.json") || exit 1
[ "$got" = "$want" ] || { echo "[version-test] FAIL: the release is $got, build.zig.zon has $want" >&2; exit 1; }
grep -q "/releases/download/$want/" "$dir/urls.txt" || { echo "[version-test] FAIL: urls.txt has no URL of $want" >&2; exit 1; }
echo "[version-test] ok: release $want = build.zig.zon"
