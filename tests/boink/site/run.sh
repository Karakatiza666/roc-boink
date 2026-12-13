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
#              (www/about.html, www/404.html)
# Checks on every site: each shell has the same bytes; each hashed name is the first 8 hex digits
# of the SHA-256 of the file and is named in the boot; the manifest lists the files; a second
# build with another wasm removes the old hashed wasm and the boot names the new one; a file of the
# user's in the output directory is not removed.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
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
  LC_ALL=C sort "$work/$c/.boink/app/site-manifest" > "$work/$c.manifest"
  diff -q "$work/$c.found" "$work/$c.manifest" > /dev/null || bad "$c: the manifest does not list the files of the site"
}

compare() { # compare CASE OUT
  local c=$1
  mkdir -p "$here/expected"
  dump "$c" "$2" > "$work/$c.actual"
  if [ "${UPDATE:-}" = 1 ]; then cp "$work/$c.actual" "$here/expected/$c.txt"; return; fi
  if ! diff -u "$here/expected/$c.txt" "$work/$c.actual" > "$work/$c.diff"; then bad "$c: not the golden expected/$c.txt"; head -30 "$work/$c.diff"; fi
}

for c in unrouted routed template hash; do
  cp -r "$here/$c" "$work/$c"
  site "$c" one.wasm
  case $c in routed) out=$work/$c/public ;; hash) out=$work/$c/out ;; *) out=$work/$c/dist ;; esac
  if ! grep -q '^exit 0$' "$work/$c.log"; then bad "$c: boink site failed"; cat "$work/$c.log"; continue; fi
  verify "$c" "$out"
  compare "$c" "$out"
done

# The summary line, the hosts' view of the shells of the routed case.
grep -q '^site: public/ (index.html, 5 static pages, 404.html)$' "$work/routed.log" || bad "routed: the summary line"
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
for c in err_shell_mount err_shell_noapp err_path err_clash err_clash_404; do
  cp -r "$here/$c" "$work/$c"
  site "$c" one.wasm
  grep -q '^exit 1$' "$work/$c.log" || bad "$c: boink site did not fail"
  [ ! -e "$work/$c/dist" ] || bad "$c: a site was written after an error"
  compare "$c" "$work/$c/dist"
done

# An app that is not a web app has no site.
mkdir -p "$work/dvui" && printf 'app [main] {\n\tpf: platform "../../../../platforms/dvui/main.roc",\n}\n' > "$work/dvui/app.roc"
(cd "$work/dvui" && "$boink" site --roc="$roc" --wasm="$work/one.wasm" app.roc) > "$work/dvui.log" 2>&1
[ $? -eq 1 ] && grep -q 'not an app of the web platform' "$work/dvui.log" || bad "dvui: a site for a platform that is not the web's"

[ $fail = 0 ] && echo "site: ok"
exit $fail
