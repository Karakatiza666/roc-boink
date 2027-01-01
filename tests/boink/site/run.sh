#!/usr/bin/env bash
# The site of a web build (RT16b, zig/boink/src/site.zig): `boink site --wasm=FILE app.roc`
# writes what `boink build` writes after roc made the wasm. Usage: run.sh <boink> <roc> <work>
# Each case of this directory is copied into <work> (the same depth below the repository root,
# so the platform paths of its app.roc hold), and boink writes its site there. The golden
# expected/<case>.txt holds boink's exit and messages, the listing of the site (the 8 hex digits of
# a hashed name read HASH), the shell and the boot. UPDATE=1 writes the goldens.
#
#   unrouted   no routes, no Build.roc: relative URLs, index.html and 404.html, `www/` copied with its
#              subdirectory, no dot file, one CSS link per top-level .css
#   routed     routes under base /docs, output `public`: a shell pair per static route (x.html and
#              x/index.html: `about`, `docs/api`, `login` of the group, `guide` without its optional
#              segment, `posts` of the rest), none for `users/[id=U64]` and the root `[...path]`
#   template   the app's own www/index.html: boink's tags before </head>, its lang and title kept
#   hash       urls(Hash): the boot reads the route from the fragment
#   err_*      WEB SHELL (a script of its own, no id="app"), WEB PATH (www/_boink), WEB CLASH
#              (www/about.html, www/404.html, www/_redirects, www/.htaccess), WEB HOSTS (a
#              file of www/hosts/ that is no host config, a staticwebapp.config.json that is no JSON)
#
# RT16g, the host configs: the golden of routed and hash has every file of the site that a host
# reads (`_redirects`, `_headers`, `staticwebapp.config.json`, `.htaccess`, `.nojekyll`) and every
# file of .boink/app/hosts/ (`vercel.json`, `firebase.json`, `nginx.conf`, `Caddyfile`), with the
# app's own rules of routed/www/hosts/ merged first; a hash site has no rewrite rules. The JSON
# files are parsed, every Apache rewrite has its file-exists guard.
# Checks on every site: each shell has the same bytes; each hashed name is the first 8 hex digits
# of the SHA-256 of the file and is named in the boot; the manifest lists the files; a second
# build with another wasm removes the old hashed wasm and the boot names the new one; a file of the
# user's in the output directory is not removed.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
fail=0
bad() { echo "FAIL site: $*"; fail=1; }
printf 'wasm bytes one' > "$work/one.wasm"
printf 'wasm bytes two, longer' > "$work/two.wasm"

site() { # site CASE WASM: boink site; the output and the exit in $work/CASE.log
  (cd "$work/$1" && "$boink" site --roc="$roc" --wasm="$work/$2" app.roc) > "$work/$1.log" 2>&1
  echo "exit $?" >> "$work/$1.log"
}

dump() { # dump CASE OUT: the golden text
  local c=$1 out=$2
  {
    sed "s|$work|WORK|g" "$work/$c.log"
    if [ -d "$out" ]; then
      echo "== files"
      (cd "$out" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
      echo "== index.html"; cat "$out/index.html"
      echo "== _boink/boot.js"; cat "$out/_boink/boot.js"
      case $c in routed|hash)
        local f
        for f in _redirects _headers staticwebapp.config.json .htaccess .nojekyll; do
          echo "== $f"; if [ -f "$out/$f" ]; then cat "$out/$f"; else echo "(none)"; fi
        done
        for f in vercel.json firebase.json nginx.conf Caddyfile; do
          echo "== .boink/app/hosts/$f"; cat "$work/$c/.boink/app/hosts/$f"
        done ;;
      esac
    fi
  } | sed 's|\.[0-9a-f]\{8\}\.|.HASH.|g'
}

hash8() { sha256sum "$1" | cut -c1-8; }

verify() { # verify CASE OUT: the checks of every site
  local c=$1 out=$2 f n h
  [ -f "$out/index.html" ] || { bad "$c: no index.html"; return; }
  while IFS= read -r f; do
    cmp -s "$out/$f" "$out/index.html" || bad "$c: the shell $f is not the bytes of index.html"
  done < <(cd "$out" && find . -name '*.html' ! -path './img/*' | sed 's|^\./||' | sort)
  while IFS= read -r f; do
    n=$(basename "$f"); h=$(echo "$n" | sed -n 's/^[a-z]*\.\([0-9a-f]\{8\}\)\.[a-z]*$/\1/p')
    [ "$h" = "$(hash8 "$out/$f")" ] || bad "$c: $f: the name is not the hash of the content ($(hash8 "$out/$f"))"
    grep -q -- "$n" "$out/_boink/boot.js" || bad "$c: the boot does not name $n"
  done < <(cd "$out" && find _boink -type f ! -name boot.js | sort)
  grep -q "$(basename "$(ls "$out"/_boink/runtime.*.js)")" "$out/index.html" || bad "$c: the shell does not name the runtime"
  grep -q "$(basename "$(ls "$out"/_boink/app.*.wasm)")" "$out/index.html" || bad "$c: the shell does not name the wasm"
  (cd "$out" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$work/$c.found"
  # Its first line is the output directory (`/ dist`).
  grep -v "^/ " "$work/$c/.boink/app/site-manifest" | LC_ALL=C sort > "$work/$c.manifest"
  diff -q "$work/$c.found" "$work/$c.manifest" > /dev/null || bad "$c: the manifest does not list the files of the site"
}

compare() { # compare CASE OUT
  local c=$1
  mkdir -p "$here/expected"
  dump "$c" "$2" > "$work/$c.actual"
  if [ "${UPDATE:-}" = 1 ]; then cp "$work/$c.actual" "$here/expected/$c.txt"; return; fi
  if ! diff -u "$here/expected/$c.txt" "$work/$c.actual" > "$work/$c.diff"; then bad "$c: not the golden expected/$c.txt"; head -30 "$work/$c.diff"; fi
}

for c in unrouted routed template template_icon hash; do
  cp -r "$here/$c" "$work/$c"
  site "$c" one.wasm
  case $c in routed) out=$work/$c/public ;; hash) out=$work/$c/out ;; *) out=$work/$c/dist ;; esac
  if ! grep -q '^exit 0$' "$work/$c.log"; then bad "$c: boink site failed"; cat "$work/$c.log"; continue; fi
  verify "$c" "$out"
  compare "$c" "$out"
done

# The default favicon (the boink logo): a shell of boink's or an app's shell with no icon gets
# favicon.svg and favicon.ico and two links; an icon link in the app's shell (template_icon), or a
# www/favicon.ico (unrouted), means no default file and no default link.
for o in routed/public template/dist hash/out; do
  cmp -s "$work/$o/favicon.svg" "$here/../../../assets/icons/favicon.svg" || bad "$o: no default favicon.svg"
  cmp -s "$work/$o/favicon.ico" "$here/../../../assets/icons/favicon.ico" || bad "$o: no default favicon.ico"
  grep -q '<link rel="icon" href="[^"]*favicon.svg" type="image/svg+xml">' "$work/$o/index.html" || bad "$o: no default icon link"
done
for c in template_icon; do
  [ ! -e "$work/$c/dist/favicon.svg" ] && [ ! -e "$work/$c/dist/favicon.ico" ] || bad "$c: a default favicon next to the app's own icon link"
  [ "$(grep -c 'rel="icon"' "$work/$c/dist/index.html")" = 1 ] || bad "$c: not one icon link"
done
cmp -s "$work/unrouted/dist/favicon.ico" "$here/unrouted/www/favicon.ico" || bad "unrouted: the app's favicon.ico is replaced"
[ ! -e "$work/unrouted/dist/favicon.svg" ] && ! grep -q 'rel="icon"' "$work/unrouted/dist/index.html" || bad "unrouted: a default icon next to the app's favicon.ico"

# Web.single (RT16c): one file at the path of `Web.single`, nothing else written. single.py checks
# each file (the data block is the wasm, the CSP names the SHA-256 of the module, no export or
# import in it, no file loaded) and gives its golden text: the head, the wasm block, the add-on
# wrappers and the boot. `single` is routed at base /docs with the app's own template (an icon and a
# stylesheet that are inlined, and `www/notes.txt`, which is told as WEB SINGLE ASSETS);
# `single_hash` is a Hash file with boink's shell.
for c in single single_hash; do
  cp -r "$here/$c" "$work/$c"
  site "$c" one.wasm
  case $c in single) out=$work/$c/out/app.html ;; *) out=$work/$c/app.html ;; esac
  if ! grep -q '^exit 0$' "$work/$c.log" || [ ! -f "$out" ]; then bad "$c: boink site failed"; cat "$work/$c.log"; continue; fi
  python3 -I "$here/single.py" check "$out" "$work/one.wasm" || bad "$c: the file"
  { sed -e "s|$work|WORK|g" -e 's/^\(single: .*\) ([0-9]* bytes:/\1 (N bytes:/' "$work/$c.log"; python3 -I "$here/single.py" dump "$out"; } > "$work/$c.actual"
  if [ "${UPDATE:-}" = 1 ]; then cp "$work/$c.actual" "$here/expected/$c.txt"; continue; fi
  if ! diff -u "$here/expected/$c.txt" "$work/$c.actual" > "$work/$c.diff"; then bad "$c: not the golden expected/$c.txt"; head -30 "$work/$c.diff"; fi
done
grep -q '^single: out/app.html (' "$work/single.log" || bad "single: the summary line"
grep -q 'WEB SINGLE ASSETS' "$work/single.log" && grep -q '`notes.txt`' "$work/single.log" || bad "single: WEB SINGLE ASSETS for notes.txt"
if grep -q 'favicon.ico`\|logo.svg`' "$work/single.log"; then bad "single: a file that is inlined is told as missing"; fi
[ ! -e "$work/single/out/index.html" ] && [ ! -d "$work/single/.boink/app/hosts" ] || bad "single: a site next to the file"
# Another output path: the old file stays and a note names it, and a file of the user's in the new
# directory that has the old file's name stays too. The next build has no note.
sed -i 's#Web.single("out/app.html")#Web.site("public")#' "$work/single/Build.roc"
mkdir -p "$work/single/public" && echo mine > "$work/single/public/app.html"
site single one.wasm
grep -q '^exit 0$' "$work/single.log" && grep -qF 'note: `out/app.html` is from the last build' "$work/single.log" || { bad "single to site: no note"; cat "$work/single.log"; }
[ -f "$work/single/out/app.html" ] && [ "$(cat "$work/single/public/app.html")" = mine ] || bad "single to site: a file was removed"
site single one.wasm
if grep -q 'from the last build' "$work/single.log"; then bad "single to site: the note comes again"; fi

# A file that is not a template.
for cmd in explain emit; do
  for f in a.md app.roc; do
    echo 'ops = Home.ops' > "$work/$f"
    msg=$(timeout 20 "$boink" $cmd "$work/$f" 2>&1); rc=$?
    [ $rc = 1 ] && grep -qF "is not a template. Name a \`.boink\` file" <<< "$msg" || bad "$cmd $f: exit $rc: $msg"
  done
  grep -qF "$work/Home.boink" <<< "$msg" || bad "$cmd app.roc does not name the root template: $msg"
done

# The summary lines, the hosts' view of the shells of the routed case.
grep -q '^site: public/ (index.html, 5 static pages, 404.html; 200 rewrites for posts/\[\.\.\.rest\], users/\[id=U64\], \[\[lang\]\]/guide)$' "$work/routed.log" || bad "routed: the summary line"
grep -q '^hosts: public/_redirects, public/_headers, public/staticwebapp.config.json, public/.htaccess, public/.nojekyll$' "$work/routed.log" || bad "routed: the hosts line"
grep -q '^merge: .boink/app/hosts/{vercel.json,firebase.json,nginx.conf,Caddyfile} (see RECIPES "Deploy a site")$' "$work/routed.log" || bad "routed: the merge line"
grep -q '^note: Azure cannot rewrite \[\[lang\]\]/guide' "$work/routed.log" || bad "routed: the Azure note"
grep -q '^note: base /docs: move _redirects and _headers to the published root$' "$work/routed.log" || bad "routed: the base note"
grep -q '^hosts: dist/_headers, dist/staticwebapp.config.json, dist/.htaccess, dist/.nojekyll$' "$work/unrouted.log" || bad "unrouted: no rules, no _redirects"
[ ! -e "$work/unrouted/dist/_redirects" ] || bad "unrouted: a _redirects with no rule"
grep -q '^hosts: out/_headers, out/staticwebapp.config.json, out/.htaccess, out/.nojekyll$' "$work/hash.log" || bad "hash: rules for a hash site"
# The JSON files parse, and the app's rules of www/hosts/ come first.
for f in "$work/routed/public/staticwebapp.config.json" "$work/hash/out/staticwebapp.config.json" "$work/unrouted/dist/staticwebapp.config.json" \
  "$work"/routed/.boink/app/hosts/*.json "$work"/hash/.boink/app/hosts/*.json "$work"/unrouted/.boink/app/hosts/*.json; do
  python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$f" 2> /dev/null || bad "not JSON: $f"
done
head -1 "$work/routed/public/_redirects" | grep -q '^/old-docs/\*  /docs/guide  301$' || bad "routed: the app's _redirects is not first"
head -1 "$work/routed/public/.htaccess" | grep -q "^# the app's own$" || bad "routed: the app's .htaccess is not first"
python3 -I -c '
import json,sys
r=json.load(open(sys.argv[1]))
assert r["routes"][0]["route"]=="/docs/admin/*", r["routes"][0]
assert "globalHeaders" in r and "401" in r["responseOverrides"] and "404" in r["responseOverrides"]
' "$work/routed/public/staticwebapp.config.json" || bad "routed: the app's staticwebapp.config.json is not merged first"
# Every rewrite of the Apache file has its own file-exists guard; no rewrite in a hash site.
rules=$(grep -c '^RewriteRule ^[^(]' "$work/routed/public/.htaccess")
guards=$(grep -B2 '^RewriteRule ^[^(]' "$work/routed/public/.htaccess" | grep -c '^RewriteCond %{REQUEST_FILENAME} !-f$')
[ "$rules" = 3 ] && [ "$guards" = 3 ] || bad "routed: .htaccess has $rules rewrites and $guards guards"
[ "$(grep -c "^RewriteRule" "$work/hash/out/.htaccess")" = 1 ] || bad "hash: a rewrite rule of a route in .htaccess (only the .html lookup)"
# The caching: the hashed names are immutable, the boot and the shells are not.
grep -A1 '^/docs/_boink/app\.[0-9a-f]\{8\}\.wasm$' "$work/routed/public/_headers" | grep -q 'immutable' || bad "routed: _headers: the wasm is not immutable"
grep -A1 '^/docs/index.html$' "$work/routed/public/_headers" | grep -q 'no-cache' || bad "routed: _headers: the shell is not revalidated"
grep -A1 '^/docs/_boink/boot.js$' "$work/routed/public/_headers" | grep -q 'no-cache' || bad "routed: _headers: boot.js is not revalidated"
for p in about docs/api login guide posts; do
  [ -f "$work/routed/public/$p.html" ] && [ -f "$work/routed/public/$p/index.html" ] || bad "routed: no $p.html and $p/index.html"
done
[ ! -e "$work/hash/out/about.html" ] || bad "hash: a shell of its own for a route (one index.html answers every route)"
for p in users 1 path; do
  [ ! -e "$work/routed/public/$p.html" ] && [ ! -e "$work/routed/public/$p" ] || bad "routed: a shell for the dynamic $p"
done
grep -q 'src="/docs/_boink/boot.js"' "$work/routed/public/about/index.html" || bad "routed: the shell's URLs have no base"
grep -q 'href="/docs/style.css"' "$work/routed/public/index.html" || bad "routed: the CSS link has no base"
[ ! -e "$work/unrouted/dist/.DS_Store" ] || bad "unrouted: a dot file of www/ was copied"
cmp -s "$here/unrouted/www/img/logo.svg" "$work/unrouted/dist/img/logo.svg" || bad "unrouted: www/img/logo.svg is not copied as it is"

# A second build with another wasm: the old hashed wasm goes, a file of the user's stays.
for c in unrouted routed; do
  case $c in routed) out=$work/$c/public ;; *) out=$work/$c/dist ;; esac
  old=$(basename "$(ls "$out"/_boink/app.*.wasm)")
  oldboot=$(cat "$out/_boink/boot.js")
  echo mine > "$out/mine.txt"
  site "$c" two.wasm
  new=$(basename "$(ls "$out"/_boink/app.*.wasm)")
  [ "$old" != "$new" ] || bad "$c: another wasm has the same name"
  [ ! -e "$out/_boink/$old" ] || bad "$c: the old $old is still in the site"
  [ -f "$out/mine.txt" ] || bad "$c: a file of the user's was removed"
  grep -q -- "$new" "$out/_boink/boot.js" || bad "$c: the boot does not name the new $new"
  grep -q -- "$old" "$out/_boink/boot.js" && bad "$c: the boot still names the old $old"
  [ "$oldboot" != "$(cat "$out/_boink/boot.js")" ] || bad "$c: the boot did not change"
  rm "$out/mine.txt"
done

# The messages.
for c in err_shell_mount err_shell_noapp err_path err_clash err_clash_404 err_clash_hosts err_hosts_json; do
  cp -r "$here/$c" "$work/$c"
  site "$c" one.wasm
  grep -q '^exit 1$' "$work/$c.log" || bad "$c: boink site did not fail"
  [ ! -e "$work/$c/dist" ] || bad "$c: a site was written after an error"
  compare "$c" "$work/$c/dist"
done

# A checkout with no packs.decode.wasm (`zig build host` makes it): only an app that opens assets needs it.
cp -r "$here/unrouted" "$work/unbuilt"
mkdir -p "$work/checkout/platforms/web"
cp -r "$root/platforms/web/main.roc" "$root/platforms/web/www" "$work/checkout/platforms/web/"
rm -f "$work/checkout/platforms/web/www/"*.wasm
touch "$work/checkout/platforms/web/www/"{audio.mixer,audio.decode,audio.opus,packs.heights}.wasm
sed -i 's|platform "[^"]*"|platform "../checkout/platforms/web/main.roc"|' "$work/unbuilt/app.roc"
site unbuilt one.wasm
grep -q '^exit 0$' "$work/unbuilt.log" || { cat "$work/unbuilt.log"; bad "unbuilt: an app with no assets got no site"; }
rm -rf "$work/unbuilt/dist"
printf 'boink:core.Asset.open!' > "$work/assets.wasm"
site unbuilt assets.wasm
grep -q '^exit 1$' "$work/unbuilt.log" && grep -q 'WEB HOST' "$work/unbuilt.log" && grep -q "$work/checkout/platforms/web/www/packs.decode.wasm" "$work/unbuilt.log" && grep -q 'zig build host' "$work/unbuilt.log" || { cat "$work/unbuilt.log"; bad "unbuilt: the missing decoder of packs is not told"; }
[ ! -e "$work/unbuilt/dist" ] || bad "unbuilt: a site was written with no decoder of packs"

# An app that is not a web app has no site.
mkdir -p "$work/dvui" && printf 'app [main] {\n\tpf: platform "../../../../platforms/dvui/main.roc",\n}\n' > "$work/dvui/app.roc"
(cd "$work/dvui" && "$boink" site --roc="$roc" --wasm="$work/one.wasm" app.roc) > "$work/dvui.log" 2>&1
[ $? -eq 1 ] && grep -q 'not an app of the web platform' "$work/dvui.log" || bad "dvui: a site for a platform that is not the web's"

[ $fail = 0 ] && echo "site: ok"
exit $fail
