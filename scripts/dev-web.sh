#!/usr/bin/env bash
# The D1 and D2 gates of `boink dev` on the web host (docs/TEMPLATES_DESIGN.md 12.1):
# tests/e2e/dev_web.mjs edits copies of examples/todomvc_l3 (L3) and examples/todomvc (a
# template) while `boink dev` serves them, in headless Chromium.
# Usage: dev-web.sh <roc> <port> (uses <port> to <port>+5). Run from the repo root after
# zig build host boink plugin-host (BOINK: another boink; level 2 needs platforms/web/dev.roc). The copies are .tmp/dev-web-l3/ and .tmp/dev-web-boink/:
# two levels deep, as examples/<app>/, so the relative paths of the app headers hold. The
# terminal of each `boink dev` is .tmp/dev-web-l3.log and .tmp/dev-web-boink.log (not in the
# app directory, which boink dev watches). A third copy, .tmp/dev-web-routed/, is the routed
# template (templates/new/web-routes, its app in src/) with `Web.base("/docs")` and a www/ subdirectory:
# tests/e2e/dev_site.mjs checks the site that boink dev serves (RT16d).
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
port=$2
cd "$root"
scripts/free-port.sh --check "$port" 6 || exit 1
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
boink=${BOINK:-zig-out/bin/boink}
[ -x "$boink" ] || { echo "no $boink: run zig build boink first" >&2; exit 1; }
[ -f platforms/web/dev.roc ] || { echo "no platforms/web/dev.roc: run zig build host first" >&2; exit 1; }
pw="$root/tools/playwright/node_modules"
[ -x "$pw/.bin/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }

l3=.tmp/dev-web-l3 tpl=.tmp/dev-web-boink
for d in "$l3" "$tpl"; do
  mkdir -p "$d"
  # A copy of an app is made new; its .boink/ (builds) stays.
  find "$d" -maxdepth 1 -type f -delete
done
cp examples/todomvc_l3/app.roc "$l3/" && cp -r examples/todomvc_l3/www "$l3/"
cp examples/todomvc/app.roc examples/todomvc/TodoMvc.boink "$tpl/"
# The todo item gets a static directive (animate:flip), so level 2 swaps a template with one.
grep -q '<li animate:flip' "$tpl/TodoMvc.boink" || sed -i 's#<li class:completed={todo.done}#<li animate:flip class:completed={todo.done}#' "$tpl/TodoMvc.boink"
grep -q '<li animate:flip class:completed' "$tpl/TodoMvc.boink" || { echo "no todo item for animate:flip in TodoMvc.boink" >&2; exit 1; }

# The routed template as an app of this checkout, with a base path and a www/ subdirectory.
rt=.tmp/dev-web-routed
rm -rf "$rt/src/www" "$rt/src/routes"
mkdir -p "$rt"
cp -r templates/new/web-routes/. "$rt/"
sed -i -e 's#{{roc-boink-web}}#../../../platforms/web/main.roc#' -e 's#{{roc-boink-core}}#../../../packages/core/main.roc#' -e 's#{{roc-boink-html}}#../../../packages/html/main.roc#' "$rt/src/app.roc"
mkdir -p "$rt/src/www/img"
printf '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8"/></svg>\n' > "$rt/src/www/img/logo.svg"
printf 'body { margin: 0 }\n' > "$rt/src/www/style.css"
# A page that imports a file (the path starts at the directory of the page) and has a transition.
printf 'from about.txt' > "$rt/src/about.txt"
{ printf '<script lang="roc">\nimport "../../about.txt" as about_txt : Str\n\nModel : { open : Bool }\n\ninit : {} -> Model\ninit = |_| { open: Bool.False }\n</script>\n\n'; sed 's#</section>#\t<i>{about_txt}</i>\n\t<button onclick={|_| open = !open}>Turn</button>\n\t{\#if open}<div id="slide" transition:slide={{ duration: 800 }} style="height: 200px"></div>{/if}\n&#' templates/new/web-routes/src/routes/about/Page.boink; } > "$rt/src/routes/about/Page.boink"
printf 'app [build] {\n\tpf: platform "../../../platforms/plugin/main.roc",\n\tplugin: "../../../packages/plugin/main.roc",\n}\n\nimport plugin.Build\nimport plugin.Web\n\nbuild : Build\nbuild = Build.{ web: Web.site("dist").base("/docs") }\n' > "$rt/src/Build.roc"

# The lazy `{#each}` (WN3): a copy of examples/lazy with 2,000 rows, and the same list as a plain
# `{#each}` of 1,500 rows (tests/e2e/dev_lazy.mjs: the dev warning, the scroll position over a
# markup edit and over a reload with the model kept).
lz=.tmp/dev-web-lazy pl=.tmp/dev-web-plain
for d in "$lz" "$pl"; do
  mkdir -p "$d"
  find "$d" -maxdepth 1 -type f -delete
  cp examples/lazy/app.roc examples/lazy/Rows.boink "$d/"
done
# The copies have no component (`Items`): a markup edit of a file with one runs a build.
sed -i -e '/^import Items$/d' -e '/<Items /d' "$lz/Rows.boink" "$pl/Rows.boink"
sed -i 's#?? 100000#?? 2000#' "$lz/Rows.boink"
sed -i -e 's#?? 100000#?? 1500#' -e 's# lazy={{ initial: 15 }} onrange={|r| shown = r}##' -e 's# lazy={{ initial: 3, overscan: 1 }}##' "$pl/Rows.boink"
grep -q '?? 2000' "$lz/Rows.boink" && grep -q '?? 1500' "$pl/Rows.boink" && ! grep -q 'lazy=' "$pl/Rows.boink" || { echo "the lazy copies of examples/lazy did not take their edits" >&2; exit 1; }

pids=()
trap 'kill "${pids[@]}" 2>/dev/null || true' EXIT
# The web template of `boink new` as an app of this checkout: its root template is in src/lib/
# (tests/e2e/dev_lib.mjs).
lib=.tmp/dev-web-lib
rm -rf "$lib/src"
mkdir -p "$lib"
cp -r templates/new/web/. "$lib/"
sed -i -e 's#{{roc-boink-web}}#../../../platforms/web/main.roc#' -e 's#{{roc-boink-core}}#../../../packages/core/main.roc#' -e 's#{{roc-boink-html}}#../../../packages/html/main.roc#' "$lib/src/app.roc"
# Level 2 finds the root of the paths of a template with an app file of another name too.
mv "$lib/src/app.roc" "$lib/src/site.roc"

dev() { # dir port [app file in dir]: boink dev in the background, with a time limit; wait for its first build
  "$boink" dev --roc="$roc" --port="$2" --max-seconds=240 "$1/${3:-app.roc}" > "$1.log" 2>&1 &
  pids+=($!)
  for _ in $(seq 600); do
    grep -q 'build 1 ok' "$1.log" && return
    grep -q 'build 1 failed\|already in use' "$1.log" && break
    sleep 0.1
  done
  cat "$1.log" >&2
  echo "boink dev for $1 did not make its first build" >&2
  exit 1
}
dev "$l3" "$port"
dev "$tpl" "$((port + 1))"
dev "$rt" "$((port + 2))" src/app.roc
dev "$lz" "$((port + 3))"
dev "$pl" "$((port + 4))"
bad=0
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  timeout "${DEV_WEB_TIMEOUT:-200}" node tests/e2e/dev_web.mjs "http://127.0.0.1:$port/" "$l3" "http://127.0.0.1:$((port + 1))/" "$tpl" || bad=1
# The lazy each: the dev warning of a plain each, the scroll position over a markup edit and a reload.
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  timeout 120 node tests/e2e/dev_lazy.mjs "http://127.0.0.1:$((port + 3))/" "$lz" "http://127.0.0.1:$((port + 4))/" || bad=1
# The site of the routed copy: the base, the history fallback, www/ subdirectories (RT16d).
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  timeout 120 node tests/e2e/dev_site.mjs "http://127.0.0.1:$((port + 2))" "$rt/src" || bad=1
# Files imported by path: edits below src/lib/. The session starts here, so the tests before
# take none of its time.
dev "$lib" "$((port + 5))" src/site.roc
PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  timeout 200 node tests/e2e/dev_lib.mjs "http://127.0.0.1:$((port + 5))/" "$lib/src" "$lib.log" || bad=1
# An app that starts with no template gets level 2 with its first one: the L3 app gets the app.roc
# and the Counter of the web template, then a markup edit of the Counter runs no build.
kill "${pids[5]}" 2>/dev/null
wait "${pids[5]}" 2>/dev/null
late=.tmp/dev-web-late
rm -rf "$late/src/lib"
mkdir -p "$late/src/lib/components"
sed 's#"\.\./\.\./#"../../../#g' examples/todomvc_l3/app.roc > "$late/src/app.roc"
dev "$late" "$((port + 5))" src/app.roc
line() { # pattern: wait for it in the terminal of the last session
  for _ in $(seq 600); do
    grep -q "$1" "$late.log" && return
    sleep 0.1
  done
  return 1
}
cp "$lib/src/site.roc" "$late/src/app.roc.new"
cp templates/new/web/src/lib/components/Counter.boink "$late/src/lib/components/"
mv "$late/src/app.roc.new" "$late/src/app.roc"
line 'build 2 ok' && sed -i 's#<b>{count}</b>#<b class="n">{count}</b>#' "$late/src/lib/components/Counter.boink"
if line 'markup 1 with no build'; then
  echo "PASS $late: level 2 from the first template on"
else
  echo "FAIL $late: no level 2 after the app got a template"; cat "$late.log"; bad=1
fi
# The kept model of a routed app with a type of its own (tests/e2e/dev_keep_web.mjs), on $port+3
# and $port+4 once the lazy sessions have ended: `Routes.Model` as the model, and inside a record.
kill "${pids[3]}" "${pids[4]}" 2>/dev/null
wait "${pids[3]}" "${pids[4]}" 2>/dev/null
for form in routed:3 wrapped:4; do
  kept=.tmp/dev-web/${form%:*}/app
  rm -rf "$kept"
  mkdir -p "$kept"
  cp -r tests/boink/dev_keep/routed/. "$kept/"
  [ "${form%:*}" = wrapped ] && cp tests/boink/dev_keep/wrapped/app.roc "$kept/"
  dev "$kept" "$((port + ${form#*:}))"
  PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
    timeout 200 node tests/e2e/dev_keep_web.mjs "http://127.0.0.1:$((port + ${form#*:}))/" "$kept" "$kept.log" $([ "${form%:*}" = wrapped ] && echo wrapped) || bad=1
done
# The terminal has each failed build's report too.
for d in "$l3" "$tpl"; do
  if grep -q 'failed in .* ms; the page keeps the last good build' "$d.log"; then
    echo "PASS $d: the terminal shows the failed build"
  else
    echo "FAIL $d: no failed build in the terminal"; bad=1
  fi
done
grep -h 'boink dev: build' "$l3.log" "$tpl.log"
# boink dev with a plugin (PL1): on $port once the L3 session has ended (tests/plugin/dev.sh;
# it needs the plugin host, zig build plugin-host).
kill "${pids[0]}" 2>/dev/null
wait "${pids[0]}" 2>/dev/null
tests/plugin/dev.sh "$boink" "$roc" "$port" || bad=1
# An app with `.export` (x86_64 Linux only): the pages as they are published, on
# $port+1 once that session has ended. Its depth is that of tests/boink/site_export/app.
if [ "$(uname -sm)" = "Linux x86_64" ]; then
  kill "${pids[1]}" 2>/dev/null
  wait "${pids[1]}" 2>/dev/null
  ex=.tmp/dev-web/export/app
  rm -rf "$ex"
  mkdir -p "$ex"
  cp -r tests/boink/site_export/app/. "$ex/"
  printf '<div>\n\t<h1>Home</h1>\n\t<p id="home-text">This text of the home page is long enough to be a static part: home ONE.</p>\n</div>\n' > "$ex/routes/Page.boink"
  sed -i 's#^\t<button id="count"#\t<p id="fixed">This text of each document is long enough to be a static part: doc ONE.</p>\n&#' "$ex/routes/docs/[slug]/Page.boink"
  dev "$ex" "$((port + 1))"
  PW="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
    timeout 150 node tests/e2e/dev_export.mjs "http://127.0.0.1:$((port + 1))/site" "$ex" || bad=1
  grep -h 'boink dev: build' "$ex.log"
fi
exit $bad
