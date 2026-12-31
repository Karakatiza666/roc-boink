#!/usr/bin/env bash
# The one-file site of `Web.single` (RT16c): the routed template (templates/new/web-routes) built
# by `boink build` as two files, a Path file (`Web.single("app.html")`) and a Hash file
# (`Web.single("hash.html").urls(Hash)`), then opened in headless Chromium over HTTP and from
# file:// by tests/e2e/single_site.mjs. Part of e2e-web-1 (scripts/e2e-web.sh), which has the web
# hosts, boink and Playwright.
# Usage: single-web.sh <roc>. Work files: .tmp/single-web-path/ and -hash/ (the app is in src/,
# three levels below the repo root, so the platform paths of the copies start with ../../../).
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "single-web: no $boink: run zig build boink first" >&2; exit 1; }
pw="$root/tools/playwright/node_modules"
[ -f "$pw/playwright/index.mjs" ] || { echo "single-web: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
file=$("$boink" flavor --pick --platform=web --axes=release) || { echo "single-web: boink flavor --pick failed" >&2; exit 1; }
[ -f "platforms/web/$file" ] || { echo "single-web: platforms/web/$file is missing: run zig build host first" >&2; exit 1; }

work=.tmp/single-web
rm -rf "$work-path" "$work-hash"

bad=0
for kind in path hash; do
	app=$work-$kind
	mkdir -p "$app"
	cp -r templates/new/web-routes/. "$app/"
	app=$app/src
	sed -i -e 's#{{roc-boink-web}}#../../../platforms/web/main.roc#' -e 's#{{roc-boink-core}}#../../../packages/core/main.roc#' -e 's#{{roc-boink-html}}#../../../packages/html/main.roc#' "$app/app.roc"
	# The Path file has a shell of its own, with a module and a text that shows until the app starts.
	[ "$kind" = path ] && mkdir -p "$app/www/lib" && echo "window.own = import.meta.url.slice(0, 5);" > "$app/www/lib/own.mjs" && printf '<!DOCTYPE html>\n<html lang="en"><head><meta charset="utf-8"><title>app</title><script type="module" src="lib/own.mjs"></script></head>\n<body><div id="app">Loading <b>app</b></div></body></html>\n' > "$app/www/index.html"
	if [ "$kind" = path ]; then out='Web.single("app.html")'; else out='Web.single("hash.html").urls(Hash)'; fi
	printf 'app [build] {\n\tpf: platform "../../../platforms/plugin/main.roc",\n\tplugin: "../../../packages/plugin/main.roc",\n}\n\nimport plugin.Build\nimport plugin.Web\n\nbuild : Build\nbuild = Build.{ web: %s }\n' "$out" > "$app/Build.roc"
	# The app first: boink takes the first .roc argument as the app, and --replace-dep names one.
	o=$("$boink" build --roc="$roc" $ROC_LOWER --opt=size --no-cache "$app/app.roc" --replace-dep ./platforms/web/main.roc "./platforms/web/$file" 2>&1)
	rc=$?
	name=app.html
	[ "$kind" = hash ] && name=hash.html
	if { [ $rc -ne 0 ] && [ $rc -ne 2 ]; } || [ ! -f "$app/$name" ]; then
		printf '%s\n' "$o" >&2
		echo "single-web: the $kind file did not build" >&2
		exit 1
	fi
	printf '%s\n' "$o" | grep '^single: '
done
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
	timeout 200 node tests/e2e/single_site.mjs "$work-path/src/app.html" "$work-hash/src/hash.html" || bad=1
exit $bad
