#!/usr/bin/env bash
# `boink new` (BN1, zig/boink/src/new.zig) with the fixture URL lists urls.txt,
# manifest-macos.json and manifest-ios.json of this directory. Usage: run.sh <boink> <roc> <work>
# 1. Every placeholder of templates/new/ resolves against the fixtures (scripts/boink-new-check.py
#    resolve); mutant: a template copy with {{roc-boink-nope}} fails.
# 1b. The template rules (scripts/boink-new-check.py rules: 1 placeholders only as header entry
#    strings, 2 no roc: entry, 3 keys are rows of the lists, 5 no filled URL), and each src/app.roc
#    parses (roc fmt of a copy); mutants: a placeholder in Counter.boink, one in the app.roc
#    body, a roc: entry, an https:// URL, a key that is no row, a template with no spec (rule 6),
#    each fails.
# 2. (--routes: the web-routes, blitz-routes and dvui-routes templates, subdirectories, not a --platform value, web, Blitz and DVUI only.) For each platform: `boink new --urls` writes the template with only its placeholders
#    replaced (compare, byte for byte); mutant: an output with one more byte fails.
#    The project has the layout of `src/`; git keeps its empty directories and ignores what a
#    build writes.
# 2b. (A3) The android app of `boink new`, with a list of local paths into this checkout, passes
#    `boink check` (roc check on platforms/android); mutant: a type error in its Counter.boink fails.
#    boink runs in the project with no app argument, so it takes src/app.roc.
# 2c. The ios app, likewise, on platforms/ios; mutant likewise.
# 2e. --ssr: the web-ssr template (not a --platform value, web only). On this checkout: boink
#    check, test and build, the pages of the built server; mutant: a type error in server.roc fails.
# 2d. The routed DVUI app, likewise, on platforms/dvui: `boink check` and `boink build`; mutant: a
#    type error in its src/routes/Layout.boink fails.
# 3. The messages: a dir that is not empty (names the dir), a dev build without --urls (a
#    versioned boink: no server on the base, and no curl on PATH), a row
#    missing from the list (names the bundle and the list, writes nothing), an unknown platform
#    (lists the template dirs), the usage lists the same platforms.
# The download (BOINK_RELEASE_BASE) needs a release boink: scripts/release-platforms.sh check.
set -u
boink=$1 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
chk="python3 -I $root/scripts/boink-new-check.py"
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)  # absolute: some lines cd into a template copy first
fail=0
bad() { echo "FAIL new_cmd: $*"; fail=1; }
templates=$(ls "$root/templates/new" | LC_ALL=C sort | paste -sd'|')
[ "$templates" = "android|blitz|blitz-routes|dvui|dvui-routes|ios|macos|web|web-routes|web-ssr" ] || bad "templates/new has $templates"
platforms="android|blitz|dvui|ios|macos|web"
$chk resolve "$root/templates/new" "$here/urls.txt" "$here/manifest-macos.json" "$here/manifest-ios.json" || bad "resolve"
cp -r "$root/templates/new" "$work/tpl-mut"
sed -i 's/{{roc-boink-core}}/{{roc-boink-nope}}/' "$work/tpl-mut/web/src/app.roc"
if $chk resolve "$work/tpl-mut" "$here/urls.txt" "$here/manifest-macos.json" "$here/manifest-ios.json" 2> "$work/mut1.log"; then bad "mutant: an unknown placeholder resolved"; fi
grep -q 'roc-boink-nope' "$work/mut1.log" || bad "mutant: no message names roc-boink-nope"
lists="$here/urls.txt $here/manifest-macos.json $here/manifest-ios.json"
# The URL list that `boink new` takes for a platform.
list_of() { case $1 in macos|ios) echo "$here/manifest-$1.json" ;; *) echo "$here/urls.txt" ;; esac; }
$chk rules "$root/templates/new" $lists || bad "rules"
for p in web web-routes web-ssr blitz blitz-routes dvui dvui-routes macos android ios; do
  cp "$root/templates/new/$p/src/app.roc" "$work/parse-$p.roc"
  "$2" fmt "$work/parse-$p.roc" > "$work/parse-$p.log" 2>&1 || bad "$p/src/app.roc does not parse: $(cat "$work/parse-$p.log")"
done
for f in server Build; do
  cp "$root/templates/new/web-ssr/src/$f.roc" "$work/parse-ssr-$f.roc"
  "$2" fmt "$work/parse-ssr-$f.roc" > "$work/parse-ssr-$f.log" 2>&1 || bad "web-ssr/src/$f.roc does not parse: $(cat "$work/parse-ssr-$f.log")"
done
mutant() { # mutant NAME FILE SED-SCRIPT EXPECTED: the rules fail on a copy with FILE changed.
  rm -rf "$work/rm"; cp -r "$root/templates/new" "$work/rm"; sed -i "$3" "$work/rm/$2"
  if $chk rules "$work/rm" $lists 2> "$work/rm.log"; then bad "rules mutant $1 passed"
  else grep -qF "$4" "$work/rm.log" || bad "rules mutant $1: $(cat "$work/rm.log")"; fi
}
mutant boink web/src/lib/components/Counter.boink '1s/^/# {{roc-boink-core}}\n/' "rule 1:"
mutant body web/src/app.roc '$a # {{roc-boink-core}}' "rule 1:"
mutant roc web/src/app.roc '2i \\troc: "{{roc-boink-core}}",' "rule 2:"
mutant url dvui/src/app.roc 's#{{roc-boink-core}}#https://example.invalid/0.0.0/roc-boink-core-c1.tar.zst#' "rule 5:"
mutant server web-ssr/src/server.roc '$a # {{roc-boink-core}}' "rule 1:"
mutant third web-ssr/src/server.roc 's/{{http}}/{{roc-boink-nope}}/' "rule 3:"
sed 's#github.com/roc-lang/http/#github.com/other/http/#' "$here/urls.txt" > "$work/foreign.txt"
if $chk rules "$root/templates/new" "$work/foreign.txt" "$here/manifest-macos.json" "$here/manifest-ios.json" 2> "$work/foreign.log"; then bad "rules: a foreign third-party URL passed"
else grep -qF "not a release of roc-lang" "$work/foreign.log" || bad "rules foreign: $(cat "$work/foreign.log")"; fi
mutant key macos/src/app.roc 's/{{roc-boink-appkit}}/{{roc-boink-nope}}/' "rule 3:"
rm -rf "$work/rm"; cp -r "$root/templates/new" "$work/rm"; rm -r "$work/rm/web/src/specs"
if $chk rules "$work/rm" $lists 2> "$work/rm.log"; then bad "rules mutant spec passed"
else grep -qF "rule 6:" "$work/rm.log" || bad "rules mutant spec: $(cat "$work/rm.log")"; fi
# layout APP: the directories of a new project are there.
layout() { local d; for d in routes lib/components lib/functions lib/types lib/services; do [ -d "$1/src/$d" ] || bad "$1: no src/$d/"; done; [ -f "$1/src/app.roc" ] && [ ! -e "$1/app.roc" ] || bad "$1: the app is not src/app.roc"; }
for p in web blitz dvui macos android ios; do
  u=$(list_of $p)
  if ! out=$(timeout 20 "$boink" new "$work/$p" --platform=$p --urls="$u" 2>&1); then bad "boink new --platform=$p: $out"; continue; fi
  next="dev"; [ $p != android ] || next="dev --host=android"; [ $p != ios ] || next="dev --host=ios"
  grep -qxF "  cd $work/$p && boink $next" <<< "$out" || bad "$p: the next step is not boink $next: $out"
  $chk compare "$root/templates/new/$p" "$work/$p" "$u" || bad "compare $p"
  ! grep -rq '{{' "$work/$p" || bad "$p: a placeholder is left"
  layout "$work/$p"
done
# In a git repository: the empty directories are kept, and what boink writes beside the app is
# ignored at its depth.
for p in web blitz dvui macos android ios; do
  g=$work/git-$p; cp -r "$work/$p" "$g"; git -C "$g" init -q && git -C "$g" add -A
  kept=$(git -C "$g" ls-files)
  for d in routes lib/functions lib/types lib/services; do grep -qxF "src/$d/.gitkeep" <<< "$kept" || bad "$p: git does not keep src/$d/"; done
  made=".boink"; [ $p != web ] || made=".boink dist"
  for d in $made; do git -C "$g" check-ignore -q "src/$d/x" || bad "$p: src/$d/ is not ignored"; done
done
# `--routes`: the web-routes template, with its subdirectories (routes/about/Page.boink ...).
if ! out=$(timeout 20 "$boink" new "$work/routed" --routes --urls="$here/urls.txt" 2>&1); then bad "boink new --routes: $out"
else
  grep -qxF "  cd $work/routed && boink dev" <<< "$out" || bad "routes: no next step in: $out"
  $chk compare "$root/templates/new/web-routes" "$work/routed" "$here/urls.txt" || bad "compare routes"
  [ -f "$work/routed/src/routes/about/Page.boink" ] && [ -f "$work/routed/src/routes/[...path]/Page.boink" ] && [ -f "$work/routed/.gitignore" ] && [ ! -e "$work/routed/src/Build.roc" ] || bad "routes: the files are not the routed template's"
  [ -d "$work/routed/src/www" ] && [ -z "$(ls -A "$work/routed/src/www")" ] || bad "routes: no empty src/www/"
  layout "$work/routed"
  grep -qx 'dist/' "$work/routed/.gitignore" && grep -qx 'dist/' "$work/web/.gitignore" || bad "dist/ is not ignored (routed, web)"
  grep -qF 'boink build writes the site into src/dist/' <<< "$out" || bad "routes: the next step does not name the site: $out"
fi
# `--ssr`: the web-ssr template; every header filled, only app.roc with the Roc pin.
if ! out=$(timeout 20 "$boink" new "$work/ssr" --ssr --urls="$here/urls.txt" 2>&1); then bad "boink new --ssr: $out"
else
  grep -qF "cd $work/ssr && boink dev" <<< "$out" && grep -qF 'server into src/build/server' <<< "$out" || bad "ssr: the next step: $out"
  $chk compare "$root/templates/new/web-ssr" "$work/ssr" "$here/urls.txt" || bad "compare ssr"
  layout "$work/ssr"
  [ -d "$work/ssr/src/www" ] && grep -qx 'build/' "$work/ssr/.gitignore" || bad "ssr: no src/www/, or build/ is not ignored"
  grep -qF 'roc:' "$work/ssr/src/server.roc" && bad "ssr: a roc: entry in server.roc"
fi
out=$(timeout 20 "$boink" new "$work/ssr-routes" --ssr --routes --urls="$here/urls.txt" 2>&1) && [ -f "$work/ssr-routes/src/server.roc" ] || bad "--ssr --routes: $out"
msg=$(timeout 20 "$boink" new "$work/r6" --ssr --platform=blitz --urls="$here/urls.txt" 2>&1) && bad "--ssr with blitz was taken"
grep -qF -- "--ssr makes a web app with a server: use --platform=web, not blitz" <<< "$msg" && [ ! -e "$work/r6" ] || bad "ssr blitz: $msg"
msg=$(timeout 20 "$boink" new "$work/r7" --platform=web-ssr --urls="$here/urls.txt" 2>&1) && bad "web-ssr as a platform was taken"
grep -qF "the platforms are $platforms" <<< "$msg" || bad "web-ssr as a platform: $msg"
grep -v '^http ' "$here/urls.txt" > "$work/nohttp.txt"
msg=$(timeout 20 "$boink" new "$work/nohttp" --ssr --urls="$work/nohttp.txt" 2>&1) && bad "--ssr with no http row was taken"
grep -qF "$work/nohttp.txt has no URL of http" <<< "$msg" && [ ! -e "$work/nohttp" ] || bad "no http row: $msg"
# --routes on Blitz: the blitz-routes template with the web one's routes tree, no www/, no site line.
if ! out=$(timeout 20 "$boink" new "$work/routed-blitz" --routes --platform=blitz --urls="$here/urls.txt" 2>&1); then bad "boink new --routes --platform=blitz: $out"
else
  grep -qxF "  cd $work/routed-blitz && boink dev" <<< "$out" || bad "routes blitz: no next step in: $out"
  $chk compare "$root/templates/new/blitz-routes" "$work/routed-blitz" "$here/urls.txt" || bad "compare routes blitz"
  diff -r "$root/templates/new/web-routes/src/routes" "$work/routed-blitz/src/routes" > /dev/null || bad "routes blitz: the routes tree is not the web one's"
  grep -qF 'platform "https://example.invalid/0.0.0/roc-boink-blitz-' "$work/routed-blitz/src/app.roc" || bad "routes blitz: the platform is not Blitz"
  [ ! -e "$work/routed-blitz/src/www" ] && [ ! -e "$work/routed-blitz/src/Build.roc" ] || bad "routes blitz: www/ or Build.roc"
  ! grep -qF 'dist/' <<< "$out" || bad "routes blitz: the next step names a site: $out"
fi
# --routes on DVUI: the dvui-routes template, the same route files as the web one, no www/.
if ! out=$(timeout 20 "$boink" new "$work/routed-dvui" --routes --platform=dvui --urls="$here/urls.txt" 2>&1); then bad "boink new --routes --platform=dvui: $out"
else
  grep -qxF "  cd $work/routed-dvui && boink dev" <<< "$out" || bad "routes dvui: no next step in: $out"
  $chk compare "$root/templates/new/dvui-routes" "$work/routed-dvui" "$here/urls.txt" || bad "compare routes dvui"
  [ "$(cd "$work/routed-dvui/src" && find routes -type f | LC_ALL=C sort)" = "$(cd "$root/templates/new/web-routes/src" && find routes -type f | LC_ALL=C sort)" ] || bad "routes dvui: the route files are not the web one's"
  grep -qF 'platform "https://example.invalid/0.0.0/roc-boink-dvui-platform-' "$work/routed-dvui/src/app.roc" || bad "routes dvui: the platform is not DVUI"
  [ ! -e "$work/routed-dvui/src/www" ] && [ ! -e "$work/routed-dvui/src/Build.roc" ] || bad "routes dvui: www/ or Build.roc"
  ! grep -qF 'dist/' <<< "$out" || bad "routes dvui: the next step names a site: $out"
fi
# macOS and the phones have no routed template: the error names the platforms that have one.
for p in macos android ios; do
  u=$(list_of $p)
  msg=$(timeout 20 "$boink" new "$work/r2-$p" --routes --platform=$p --urls="$u" 2>&1) && bad "--routes with $p was taken"
  grep -qF -- "--routes makes a routed app on --platform=blitz|dvui|web, not a $p app" <<< "$msg" || bad "routes $p: $msg"
  [ ! -e "$work/r2-$p" ] || bad "--routes with $p wrote $work/r2-$p"
done
msg=$(timeout 20 "$boink" new "$work/r4" --routes --platform=foo --urls="$here/urls.txt" 2>&1) && bad "--routes with an unknown platform was taken"
grep -qF "the platforms are $platforms" <<< "$msg" || bad "routes foo: $msg"
msg=$(timeout 20 "$boink" new "$work/r3" --platform=web-routes --urls="$here/urls.txt" 2>&1) && bad "web-routes as a platform was taken"
grep -qF "the platforms are $platforms" <<< "$msg" || bad "web-routes as a platform: $msg"
msg=$(timeout 20 "$boink" new "$work/r5" --platform=blitz-routes --urls="$here/urls.txt" 2>&1) && bad "blitz-routes as a platform was taken"
grep -qF "the platforms are $platforms" <<< "$msg" || bad "blitz-routes as a platform: $msg"
cp -r "$work/web" "$work/web-mut"; printf ' ' >> "$work/web-mut/src/app.roc"
if $chk compare "$root/templates/new/web" "$work/web-mut" "$here/urls.txt" 2> /dev/null; then bad "mutant: a changed output passed compare"; fi
# The macOS CI step boink-test makes .tmp/fresh: its relative URLs start at .tmp/fresh/src.
ci=$(sed -n '/name: boink test --host=macos/,/zig-out\/bin\/boink new/p' "$root/.github/workflows/macos.yml" | grep -oE '(\.\./)+[a-z/]+/main\.roc')
[ "$(wc -w <<< "$ci")" = 3 ] || bad "the macos.yml boink-test step: 3 relative URLs expected, got: $ci"
for u in $ci; do
  [ -f "$(realpath -m "$root/.tmp/fresh/src/$u")" ] || bad "the macos.yml boink-test step: $u is no file from .tmp/fresh/src"
done
# The android template is an app of this checkout's Android platform (A3).
loc=$work/android-local
abs() { case $1 in /*) echo "$1" ;; *) echo "$PWD/$1" ;; esac; }
aboink=$(abs "$boink") aroc=$(abs "$2")
rel=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$loc/src")
printf 'roc-boink-android %s\nroc-boink-core %s\nroc-boink-mobile %s\n' "$rel/platforms/android/main.roc" "$rel/packages/core/main.roc" "$rel/packages/mobile/main.roc" > "$work/local.txt"
if ! out=$(timeout 20 "$boink" new "$loc" --platform=android --urls="$work/local.txt" 2>&1); then bad "boink new --platform=android (local): $out"
else
  out=$(cd "$loc" && timeout 300 "$aboink" check --roc="$aroc" 2>&1) || bad "boink check of the android app: $out"
  sed -i 's/variant={Filled}/variant={Filld}/' "$loc/src/lib/components/Counter.boink"
  (cd "$loc" && timeout 300 "$aboink" check --roc="$aroc" > /dev/null 2>&1) && bad "mutant: a type error in the android Counter.boink passed boink check"
fi
# The ios template is an app of this checkout's iOS platform (MI6).
loci=$work/ios-local
reli=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$loci/src")
printf '{"files": [{"name": "roc-boink-ios", "url": "%s"}, {"name": "roc-boink-core", "url": "%s"}, {"name": "roc-boink-mobile", "url": "%s"}]}\n' "$reli/platforms/ios/main.roc" "$reli/packages/core/main.roc" "$reli/packages/mobile/main.roc" > "$work/local-ios.json"
if ! out=$(timeout 20 "$boink" new "$loci" --platform=ios --urls="$work/local-ios.json" 2>&1); then bad "boink new --platform=ios (local): $out"
else
  out=$(cd "$loci" && timeout 300 "$aboink" check --roc="$aroc" 2>&1) || bad "boink check of the ios app: $out"
  sed -i 's/variant={Filled}/variant={Filld}/' "$loci/src/lib/components/Counter.boink"
  (cd "$loci" && timeout 300 "$aboink" check --roc="$aroc" > /dev/null 2>&1) && bad "mutant: a type error in the ios Counter.boink passed boink check"
fi
# The routed DVUI template is an app of this checkout's DVUI platform: it checks and builds (the archive; no host is linked).
locd=$work/dvui-local
reld=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$locd/src")
printf 'roc-boink-dvui-platform %s\nroc-boink-core %s\nroc-boink-dvui %s\n' "$reld/platforms/dvui/main.roc" "$reld/packages/core/main.roc" "$reld/packages/dvui/main.roc" > "$work/local-dvui.txt"
if ! out=$(timeout 20 "$boink" new "$locd" --routes --platform=dvui --urls="$work/local-dvui.txt" 2>&1); then bad "boink new --routes --platform=dvui (local): $out"
else
  out=$(cd "$locd" && timeout 300 "$aboink" check --roc="$aroc" 2>&1) || bad "boink check of the routed dvui app: $out"
  out=$(cd "$locd" && timeout 400 "$aboink" build --roc="$aroc" --target=x64glibc --output="$(abs "$work")/dvui-routes.a" 2>&1) && [ -s "$work/dvui-routes.a" ] || bad "boink build of the routed dvui app: $out"
  sed -i 's/Route.href(About)/Route.href(Abut)/' "$locd/src/routes/Layout.boink"
  (cd "$locd" && timeout 300 "$aboink" check --roc="$aroc" > /dev/null 2>&1) && bad "mutant: a type error in the dvui src/routes/Layout.boink passed boink check"
fi
# The --ssr app on this checkout: check, build, the pages of the built server, and its spec.
# basic-webserver and http are the pins of the SSR example (Roc downloads them once).
locs=$work/ssr-local
rels=$(python3 -I -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$root" "$locs/src")
webserver=$(sed -n 's/^webserver=//p' "$root/scripts/e2e-deploy.sh")
http=$(grep -o 'https://github.com/roc-lang/http/[^"]*' "$root/examples/ssr/server.roc")
printf 'roc-boink-web %s\nroc-boink-core %s\nroc-boink-html %s\nroc-boink-plugin %s\nroc-boink-plugin-api %s\nbasic-webserver %s\nhttp %s\n' \
  "$rels/platforms/web/main.roc" "$rels/packages/core/main.roc" "$rels/packages/html/main.roc" "$rels/platforms/plugin/main.roc" "$rels/packages/plugin/main.roc" "$webserver" "$http" > "$work/local-ssr.txt"
if ! out=$(timeout 20 "$boink" new "$locs" --ssr --urls="$work/local-ssr.txt" 2>&1); then bad "boink new --ssr (local): $out"
else
  out=$(cd "$locs" && timeout 400 "$aboink" check --roc="$aroc" 2>&1) || bad "boink check of the ssr app: $out"
  out=$(cd "$locs" && timeout 500 "$aboink" test --roc="$aroc" 2>&1) && grep -qF "1 of 1 passed" <<< "$out" || bad "boink test of the ssr app: $out"
  if ! out=$(cd "$locs" && timeout 500 "$aboink" build --roc="$aroc" 2>&1); then bad "boink build of the ssr app: $out"
  else
    port=$((8900 + RANDOM % 100))
    (cd "$locs" && PORT=$port BOINK_WWW=src/dist exec src/build/server > "$work/ssr-server.log" 2>&1) &
    server=$!
    timeout 30 bash -c 'until curl -s -o /dev/null "http://127.0.0.1:$1/"; do sleep 0.2; done' _ $port || bad "the ssr server did not start: $(cat "$work/ssr-server.log")"
    get() { curl -s -m 20 -o "$work/ssr.body" -w '%{http_code}' "http://127.0.0.1:$port$1"; }
    [ "$(get /about)" = 200 ] && grep -qF '<title>About</title>' "$work/ssr.body" && grep -qF 'The page of the URL /about' "$work/ssr.body" && grep -qF 'id="boink-flags"' "$work/ssr.body" || bad "ssr server /about: $(cat "$work/ssr.body")"
    [ "$(get /nope)" = 404 ] && grep -qF 'Nothing at /nope' "$work/ssr.body" || bad "ssr server /nope: $(cat "$work/ssr.body")"
    boot=$(get /_boink/boot.js)
    [ "$boot" = 200 ] || bad "ssr server: boot.js answered $boot"
    kill "$server" 2> /dev/null; wait "$server" 2> /dev/null
  fi
  sed -i 's/Ssr.check_size(flags)/Ssr.check_size(1)/' "$locs/src/server.roc"
  (cd "$locs" && timeout 400 "$aboink" check --roc="$aroc" > /dev/null 2>&1) && bad "mutant: a type error in src/server.roc passed boink check"
fi
# The messages.
msg=$(timeout 20 "$boink" new "$work/web" --urls="$here/urls.txt" 2>&1) && bad "a non-empty dir was taken"
grep -qF "$work/web is not empty" <<< "$msg" || bad "non-empty: $msg"
# A dev build has no release; a versioned one (zig build boink-test) gets no answer from a
# closed local port (no network).
if "$boink" --version | grep -q dev; then
  msg=$(timeout 20 "$boink" new "$work/dev" 2>&1) && bad "a dev build made an app with no --urls"
  grep -qF "dev build (version dev)" <<< "$msg" && grep -qF -- "--urls FILE" <<< "$msg" || bad "dev: $msg"
else
  msg=$(BOINK_RELEASE_BASE=http://127.0.0.1:1/ timeout 90 "$boink" new "$work/dev" 2>&1) && bad "no server made an app"
  grep -qF "cannot download http://127.0.0.1:1/" <<< "$msg" && grep -qF -- "--urls FILE" <<< "$msg" || bad "no server: $msg"
  [ ! -e "$work/dev" ] || bad "no server wrote $work/dev"
  # A base that only starts like the test server is not one: HTTPS only, so curl refuses http.
  msg=$(BOINK_RELEASE_BASE=http://127.0.0.1.example.com/ timeout 90 "$boink" new "$work/lookalike" 2>&1) && bad "a look-alike http base made an app"
  grep -qF "cannot download http://127.0.0.1.example.com/" <<< "$msg" && grep -qF -- "--urls FILE" <<< "$msg" || bad "look-alike base: $msg"
  [ ! -e "$work/lookalike" ] || bad "a look-alike base wrote $work/lookalike"
  # No curl on PATH: a clear message, no crash.
  mkdir -p "$work/nocurl-path"
  msg=$(timeout 20 env PATH="$work/nocurl-path" BOINK_RELEASE_BASE=http://127.0.0.1:1/ "$boink" new "$work/nocurl" 2>&1); rc=$?
  [ $rc = 1 ] || bad "no curl: exit $rc (not 1): $msg"
  grep -qF "cannot run curl" <<< "$msg" && grep -qF -- "--urls FILE" <<< "$msg" || bad "no curl: $msg"
  [ ! -e "$work/nocurl" ] || bad "no curl wrote $work/nocurl"
fi
grep -v '^roc-boink-html ' "$here/urls.txt" > "$work/nohtml.txt"
msg=$(timeout 20 "$boink" new "$work/nohtml" --urls="$work/nohtml.txt" 2>&1) && bad "a missing row was taken"
grep -qF "$work/nohtml.txt has no URL of roc-boink-html" <<< "$msg" || bad "missing row: $msg"
[ ! -e "$work/nohtml" ] || bad "a missing row wrote $work/nohtml"
msg=$(timeout 20 "$boink" new "$work/m" --platform=macos --urls="$here/urls.txt" 2>&1) && bad "macos from urls.txt was taken"
grep -qF -- "--urls manifest-macos.json" <<< "$msg" || bad "macos hint: $msg"
msg=$(timeout 20 "$boink" new "$work/i" --platform=ios --urls="$here/urls.txt" 2>&1) && bad "ios from urls.txt was taken"
grep -qF -- "--urls manifest-ios.json" <<< "$msg" || bad "ios hint: $msg"
msg=$(timeout 20 "$boink" new "$work/x" --platform=foo 2>&1) && bad "an unknown platform was taken"
grep -qF "the platforms are $platforms" <<< "$msg" || bad "unknown platform: $msg"
msg=$(timeout 20 "$boink" 2>&1)
grep -qF "boink new <dir> [--platform=$platforms] [--routes] [--ssr] [--urls=<file>]" <<< "$msg" || bad "usage: $msg"
[ $fail = 0 ] && echo "[new_cmd] passed"
exit $fail
