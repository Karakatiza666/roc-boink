#!/usr/bin/env bash
# The keyed Roc cache of scripts/roc-env.sh, with a fake home and no network. roc cannot download
# a package when `packages` of its cache is a link, so `packages` must be a real directory:
#   each package of the home cache is a link in it, and a new entry stays out of the home cache;
#   a second call keeps the cache; eight calls at one time make one whole cache and no leftovers;
#   new_home of scripts/release-lib.sh copies a linked package as files.
# Usage: bash tests/ci/roc_cache_test.sh [ROOT] (the tree whose scripts are read; the revert check passes a copy).
set -u
ROOT=${1:-$(cd "$(dirname "$0")/../.." && pwd)}
W=$(cd "$(dirname "$0")/../.." && pwd)/.tmp/ci-roc-cache-test
rm -rf "$W" && mkdir -p "$W/repo/scripts" "$W/repo/packages/core" "$W/repo/platforms/web" "$W/repo/examples/ssr_l3" || exit 2
fail=0
check() { if eval "$2"; then echo "[roc-cache-test] ok: $1"; else echo "[roc-cache-test] FAIL: $1"; fail=1; fi; }
cp "$ROOT/scripts/roc-env.sh" "$ROOT/scripts/release-lib.sh" "$W/repo/scripts/"
echo core > "$W/repo/packages/core/Core.roc"
echo 'ws: "https://example.com/r/HashA.tar.zst"' | tee "$W/repo/platforms/web/main.roc" > "$W/repo/examples/ssr_l3/server.roc"
git init -q "$W/repo"
export HOME=$W/home
P=$HOME/.cache/roc/packages
mkdir -p "$P/HashA" "$P/HashB" "$HOME/.cache/roc/toolchains/t"
echo a > "$P/HashA/main.roc"; touch "$P/HashA.deps" "$P/HashB.deps"
unset XDG_CACHE_HOME ROC_CACHE_KEY ZIG_GLOBAL_CACHE_DIR
keyed() { bash -c 'cd "$1" && . scripts/roc-env.sh && echo "$XDG_CACHE_HOME"' _ "$W/repo"; }

c=$(keyed)/roc
check "packages is a real directory" '[ -d "$c/packages" ] && [ ! -L "$c/packages" ]'
check "the packages of the home cache are there" '[ -f "$c/packages/HashA/main.roc" ] && [ -d "$c/packages/HashB" ] && [ -e "$c/packages/HashA.deps" ]'
check "the toolchains are there" '[ -d "$c/toolchains/t" ]'
mkdir "$c/packages/HashNew"
check "a new package stays out of the home cache" '[ ! -e "$P/HashNew" ]'
check "a second call keeps the cache" '[ "$(keyed)/roc" = "$c" ] && [ -d "$c/packages/HashNew" ]'

rm -rf "$W/repo/.tmp"
for _ in 1 2 3 4 5 6 7 8; do keyed > /dev/null & done
wait
check "eight calls at one time make one whole cache" '[ "$(ls -A "$W/repo/.tmp/roc-cache" | wc -l)" = 1 ] && [ "$(ls -A "${c%/roc}")" = roc ] && [ "$(ls "$c/packages" | wc -l)" = 4 ]'

(cd "$W/repo" && . scripts/roc-env.sh && . scripts/release-lib.sh && new_home "$W/sandbox") > /dev/null
check "new_home copies a linked package as files" '[ -f "$W/sandbox/.cache/roc/packages/HashA/main.roc" ] && [ ! -L "$W/sandbox/.cache/roc/packages/HashA" ] && [ ! -L "$W/sandbox/.cache/roc/packages/HashA.deps" ]'
[ "$fail" = 0 ] && rm -rf "$W"
exit "$fail"
