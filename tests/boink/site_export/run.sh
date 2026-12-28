#!/usr/bin/env bash
# `boink build` of an app with `.export` (docs/design/static-export-design.md 4.1, 8): an HTML file for
# each URL. export.zig has the unit tests of the shell and of the URLs.
# Usage: run.sh <boink> <roc> <work dir> (the work dir is as deep as this directory)
#
# | Case      | App                                       | Expected                                         |
# |-----------|-------------------------------------------|--------------------------------------------------|
# | site      | app/ under /site, its own www/index.html  | files.txt; title and body in the shell, escaped; a guarded page is the empty shell, with nothing of the page; 404.html is the not-found page; no slug in the boot, no rewrite; boot.txt |
# | gone      | a slug less                               | its two files go                                 |
# | script    | a `<script>` in static and in live content | STATIC SCRIPT for the static one only           |
# | crash     | a page crashes                            | EXPORT CRASH with its URL, exit 1, no file of the site changed |
# | page      | `pages` with a URL two times, and an empty one | EXPORT PAGE, exit 1, no file changed        |
# | names     | two URLs that differ only in case, and names that Windows cannot hold | EXPORT PAGE for each, exit 1, no file changed; with no site before, no site |
# | open      | the route has no `pages`                  | 404.html and `_boink_shell/` are the empty page, the hosts rewrite to it, "not rendered" |
# | explain   | no flag                                   | the static parts are shown                       |
# | without   | no `.export`                              | no page is rendered, no trace of export in the boot |
# | own-sitemap | `www/sitemap.xml`                       | it is the site's, with a note in the summary     |
# | hash, single | `.urls(Hash)`, `Web.single`            | EXPORT SITE                                      |
# | origin    | an `origin` with a path                   | WEB ORIGIN                                       |
#
# BLESS=1 writes the goldens.
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
fail=0
bad() { echo "FAIL site_export: $*"; fail=1; }
rm -rf "$work"; mkdir -p "$(dirname "$work")"; cp -r "$here" "$work"
work=$(cd "$work" && pwd)
app=$work/app dist=$work/app/dist
doc="$app/routes/docs/[slug]/Page.boink"

build() { (cd "$app" && timeout 600 "$boink" build --roc="$roc" app.roc) > "$work/$1.log" 2>&1; }
good() { build "$1" || { bad "$1: exit $?"; tail -40 "$work/$1.log"; exit 1; }; }
has() { grep -qF -- "$2" "$1" || { bad "$3: no \`$2\` in ${1#"$work"/}"; head -c 3000 "$1"; }; }
hasnt() { ! grep -qF -- "$2" "$1" || bad "$3: \`$2\` in ${1#"$work"/}"; }
# The names of the files, the hashes as HASH.
names() { (cd "$dist" && find . -type f | sed -E 's/\.[0-9a-f]{8}\./.HASH./' | LC_ALL=C sort); }
sums() { (cd "$dist" && find . -type f -exec sha256sum {} + | LC_ALL=C sort -k2); }
golden() {
  [ -z "${BLESS:-}" ] || cp "$work/$1.got" "$here/$1.txt"
  diff -u "$here/$1.txt" "$work/$1.got" || bad "$1.txt differs"
}

good site
names > "$work/files.got"; golden files
sed -E 's/\.[0-9a-f]{8}\./.HASH./g' "$dist/_boink/boot.js" > "$work/boot.got"; golden boot
has "$work/site.log" 'dist/ (5 pages rendered, 404.html, sitemap.xml)' site
has "$work/site.log" 'not rendered: /members (its guard redirects to /login)' site
page=$dist/docs/intro.html
has "$page" '<title>Intro &amp; &lt;start&gt;</title>' site
has "$page" '<main id="app" class="wide"><div style="display: contents">' site
# Static parts have a mark in the file, and their text is not in the wasm (scripts/static-dom.sh).
has "$page" '<h1 data-boink-static="">Intro &amp; &lt;start&gt;</h1>' site
has "$work/site.log" 'wasm: ' site
has "$page" '<footer>The foot</footer>' site
has "$page" 'href="/site/docs/intro" class="here"' site
hasnt "$page" 'Wait' site
hasnt "$page" 'name="boink-' site
cmp "$page" "$dist/docs/intro/index.html" || bad "site: the two files of a page differ"
has "$dist/index.html" '<h1>Home</h1>' site
has "$dist/index.html" '<title>The site &amp; more</title>' site
has "$dist/members.html" 'Wait <main>...</main></main>' site
hasnt "$dist/members.html" 'boink-404' site
! grep -rqF SECRET "$dist" --include='*.html' || bad "site: a hidden page is in a file"
has "$dist/404.html" '<meta name="boink-404">' site
has "$dist/404.html" '<title>Not found</title>' site
[ ! -e "$dist/_redirects" ] && [ ! -e "$dist/_boink_shell" ] || bad "site: a rewrite"
has "$dist/_headers" '/site/docs/:slug' site
# A tag of a page takes the place of the shell's one, which the other pages keep for the router to swap.
[ "$(grep -c 'name="description"' "$page")" = 1 ] || bad "site: not one description"
has "$page" '<meta name="description" content="About Intro &amp;' site
has "$dist/index.html" '<meta data-boink-head name="description" content="The site">' site

# The `origin`: a canonical link on each rendered page, the page's own one first, and the sitemap.
has "$page" '<link rel="canonical" href="https://example.com/site/docs/intro" data-boink-head>' site
has "$dist/index.html" '<link rel="canonical" href="https://example.com/site/" data-boink-head>' site
has "$dist/login.html" '<link rel="canonical" href="https://example.com/site/in" data-boink-head>' site
[ "$(grep -o 'rel="canonical"' "$dist/login.html" | wc -l)" = 1 ] || bad "site: not one canonical link"
hasnt "$dist/members.html" 'canonical' site
# The values of a custom element: a text and a number are attributes in the file, a list is not.
has "$dist/login.html" '<x-name id="name" size="2" value="ada"></x-name>' site
hasnt "$dist/404.html" 'canonical' site
cp "$dist/sitemap.xml" "$work/sitemap.got"; golden sitemap

echo mine > "$app/www/sitemap.xml"
good own-sitemap
[ "$(cat "$dist/sitemap.xml")" = mine ] || bad "own-sitemap: not the app's"
has "$work/own-sitemap.log" 'note: the site has your www/sitemap.xml; boink wrote none' own-sitemap
hasnt "$work/own-sitemap.log" ', sitemap.xml)' own-sitemap
rm "$app/www/sitemap.xml"

cp "$doc" "$work/doc"
sed -i 's/d.slug != "a b\/ü"/d.slug == "intro"/' "$doc"
good gone
[ -e "$dist/docs/intro.html" ] && [ ! -e "$dist/docs/loads.html" ] && [ ! -e "$dist/docs/loads" ] || bad "gone: the files of a page that is gone"

sed 's|^	<p>.*|	<p>{Nav.text(params.slug)} <script src="/static.js"></script></p>\n	<p>{n} <script src="/live.js"></script></p>|' "$work/doc" > "$doc"
good script
[ "$(grep -c 'STATIC SCRIPT' "$work/script.log")" = 1 ] || bad "script: not one warning"
has "$work/script.log" '<script src="/static.js">' script

sums > "$work/before"
sed 's/^init = |_| { n: 0 }/init = |p| if (p.slug == "loads") { crash "no data" } else { n: 0 }/' "$work/doc" > "$doc"
grep -q 'crash "no data"' "$doc" || bad "crash: the app has none"
if build crash; then bad "crash: exit 0"; fi
has "$work/crash.log" 'EXPORT CRASH' crash
has "$work/crash.log" '/docs/loads: no data' crash
sums | cmp - "$work/before" || bad "crash: the site changed"

sed 's/^pages = .*/pages = [{ slug: "intro" }, { slug: "intro" }, { slug: "" }]/' "$work/doc" > "$doc"
if build page; then bad "page: exit 0"; fi
has "$work/page.log" 'EXPORT PAGE' page
has "$work/page.log" 'has the URL /docs/intro, and so has the value `{ slug: "intro" }`. Give each URL one time.' page
has "$work/page.log" '| pages : List(' page
[ "$(grep -c 'EXPORT PAGE' "$work/page.log")" = 2 ] || { bad "page: not two messages"; cat "$work/page.log"; }
sums | cmp - "$work/before" || bad "page: the site changed"

sed 's/^pages = .*/pages = [{ slug: "intro" }, { slug: "Intro" }, { slug: "con.v2" }, { slug: "a:b" }, { slug: "end." }]/' "$work/doc" > "$doc"
if build names; then bad "names: exit 0"; fi
has "$work/names.log" 'whose file docs/Intro.html differs only in case from the file docs/intro.html of /docs/intro.' names
has "$work/names.log" 'whose part `con.v2` cannot be a file name on Windows: CON is the name of a device.' names
has "$work/names.log" 'whose part `a%3Ab` cannot be a file name on Windows: it has the character `:`.' names
has "$work/names.log" 'whose part `end.` cannot be a file name on Windows: it ends with a dot.' names
[ "$(grep -c 'EXPORT PAGE' "$work/names.log")" = 4 ] || { bad "names: not four messages"; cat "$work/names.log"; }
sums | cmp - "$work/before" || bad "names: the site changed"
mv "$dist" "$work/dist.before"
if build names; then bad "names: exit 0 with no site"; fi
[ ! -e "$dist" ] || bad "names: a site was written"
mv "$work/dist.before" "$dist"

sed '/^pages/d' "$work/doc" > "$doc"
good open
has "$work/open.log" '(2 pages rendered, 404.html is the empty page, sitemap.xml; 200 rewrites for docs/[slug])' open
has "$work/open.log" 'not rendered: docs/[slug] (no `pages`; 404.html answers it)' open
has "$dist/_redirects" '/site/docs/:slug  /site/_boink_shell/  200' open
has "$dist/404.html" 'Wait <main>...</main></main>' open
hasnt "$dist/404.html" 'boink-404' open
cmp "$dist/404.html" "$dist/_boink_shell/index.html" || bad "open: the shell"
has "$dist/index.html" '<h1>Home</h1>' open

cp "$work/doc" "$doc"
(cd "$app" && timeout 300 "$boink" explain --roc="$roc" "routes/docs/[slug]/Page.boink") > "$work/explain.log" 2>&1 || bad "explain: exit $?"
has "$work/explain.log" '  html  <boink:title>' explain
(cd "$app" && timeout 300 "$boink" explain --export --roc="$roc" "routes/docs/[slug]/Page.boink") 2>&1 | cmp - "$work/explain.log" || bad "explain: not as with --export"

cp "$app/Build.roc" "$work/Build.roc"
sed -i 's/\.export({ origin: "https:\/\/example.com" })//' "$app/Build.roc"
good without
has "$work/without.log" 'dist/ (index.html, ' without
hasnt "$dist/index.html" '<h1>Home</h1>' without
[ ! -e "$dist/sitemap.xml" ] || bad "without: a sitemap is left"
for w in pages: title: boink-404; do hasnt "$dist/_boink/boot.js" "$w" without; done
[ ! -e "$dist/docs" ] || bad "without: a page is left"

for k in 'hash|EXPORT SITE|Web.site("dist").urls(Hash).export({})|A page with a hash URL has no file of its own.' \
         'single|EXPORT SITE|Web.single("one.html").export({})|`Web.single` is one file.' \
         'origin|WEB ORIGIN|Web.site("dist").export({ origin: "https://example.com/docs" })|The origin `https://example.com/docs` of `.export` has a path'; do
  IFS='|' read -r n title web text <<< "$k"
  sed "s|Web.site(\"dist\").*export(.*) }|$web }|" "$work/Build.roc" > "$app/Build.roc"
  if build "$n"; then bad "$n: exit 0"; fi
  has "$work/$n.log" "$title" "$n"
  has "$work/$n.log" "$text" "$n"
done
[ $fail = 0 ] && echo "site_export ok"
exit $fail
