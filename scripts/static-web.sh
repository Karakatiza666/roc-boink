#!/usr/bin/env bash
# The exported pages in the browser (docs/design/static-export-design.md 5.3, 5.4, 7.5): the routed app
# tests/static_site, built by `boink build --check` and opened in headless Chromium by
# tests/e2e/static_site.mjs, which completes its HTML files; the app with no routes
# tests/static_flags, for the flags after a restart. Part of e2e-web-1 (scripts/e2e-web.sh),
# which has the web hosts, boink and Playwright. Then the site that `.export` writes, as it is:
# tests/boink/site_export/app in tests/e2e/site_export.mjs, and the recursion of tests/static_rec in
# tests/e2e/static_rec.mjs (both x86_64 Linux only, as the export).
# Usage: static-web.sh <roc>. Work files: .tmp/static-web/ (two levels below the repo root, as the app,
# so its platform paths hold).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "static-web: no $boink: run zig build boink first" >&2; exit 1; }
pw="$root/tools/playwright/node_modules"
[ -f "$pw/playwright/index.mjs" ] || { echo "static-web: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }

app=.tmp/static-web
rm -rf "$app"
cp -r tests/static_site "$app"
# The check host: it has the page render (`render_page`) and the render law.
o=$("$boink" build --check --roc="$roc" $ROC_LOWER --opt=size --no-cache "$app/app.roc" 2>&1)
rc=$?
if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$app/dist/index.html" ]; then
	printf '%s\n' "$o" >&2
	echo "static-web: tests/static_site did not build" >&2
	exit 1
fi
# An app with no routes (tests/static_flags): a restart gives it its own flags again.
flags=.tmp/static-flags
rm -rf "$flags"
cp -r tests/static_flags "$flags"
o=$("$boink" build --check --roc="$roc" $ROC_LOWER --opt=size --no-cache "$flags/app.roc" 2>&1)
rc=$?
if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$flags/dist/index.html" ]; then
	printf '%s\n' "$o" >&2
	echo "static-web: tests/static_flags did not build" >&2
	exit 1
fi
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
	timeout 200 node tests/e2e/static_site.mjs "$app/dist" "$flags/dist" || exit 1

[ "$(uname -sm)" = "Linux x86_64" ] || { echo "static-web: no export on this system, tests/e2e/site_export.mjs is left out"; exit 0; }
# Four levels below the root, as the app.
app=.tmp/static-web/site_export/app
mkdir -p "$app"
cp -r tests/boink/site_export/app/. "$app"
o=$("$boink" build --check --roc="$roc" $ROC_LOWER --opt=size --no-cache "$app/app.roc" 2>&1)
rc=$?
if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$app/dist/docs/intro.html" ]; then
	printf '%s\n' "$o" >&2
	echo "static-web: tests/boink/site_export/app did not build" >&2
	exit 1
fi
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
	timeout 200 node tests/e2e/site_export.mjs "$app/dist" || exit 1
# Recursive snippets inside `{#each}`, exported and hydrated: the templates of their golden case.
app=.tmp/static-rec
rm -rf "$app"
cp -r tests/static_rec "$app"
cp tests/boink/warn_clean_rec_outer/{Page,Rows,Mark}.boink tests/boink/warn_clean_rec_outer/Tree.roc "$app"
o=$("$boink" build --check --roc="$roc" $ROC_LOWER --opt=size --no-cache "$app/app.roc" 2>&1)
rc=$?
if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$app/dist/index.html" ]; then
	printf '%s\n' "$o" >&2
	echo "static-web: tests/static_rec did not build" >&2
	exit 1
fi
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
	timeout 200 node tests/e2e/static_rec.mjs "$app/dist"
