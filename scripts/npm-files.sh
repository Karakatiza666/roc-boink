#!/usr/bin/env bash
# The files of npm packages that an app names by their path (zig/boink/src/pkgfile.zig). The apps are
# tests/npm_files/{app,routed}, their packages are tests/npm_files/packages, and nothing comes from the network.
#   1. The messages, for a site and for the native targets. tests/npm_files/messages.txt has what boink says
#      (BLESS=1 writes it, and licenses.txt).
#   2. The apps in headless Chromium (tests/e2e/npm_files.mjs): a site, one file, a static export with a base
#      path (x86_64 Linux only), and `boink dev`.
# Usage: scripts/npm-files.sh <roc> <port of boink dev>  (BOINK=<boink>)
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
roc=$1 port=$2
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "npm-files: no $boink: run zig build boink first" >&2; exit 1; }
export TMPDIR="$root/.tmp/tmp" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" PW="$root/tools/playwright/node_modules/playwright/index.mjs"
test=tests/npm_files work=.tmp/npm-files
rm -rf .tmp/npm-files
mkdir -p "$TMPDIR" "$work"
fail=0
bad() { echo "FAIL npm-files: $*"; fail=1; }

# app <name> [<which>]: a copy of the app with its packages, as deep as the original.
app() {
	dir=$work/$1
	cp -r "$test/${2:-app}" "$dir"
	cp -r "$test/packages" "$dir/node_modules"
	mkdir -p "$dir/.boink/node_modules" "$dir/node_modules/type/css/files"
	mv "$dir/node_modules/bare" "$dir/.boink/node_modules/bare"
	cp platforms/blitz/host/fonts/NotoSans-Regular-subset.ttf "$dir/node_modules/type/css/files/type.ttf"
}
run_boink() { timeout 600 "$boink" "$1" --roc="$roc" "${@:2}" "$dir/app.roc" > "$work/log" 2>&1; }
# said <case> <exit code>: the messages in the log, for messages.txt.
said() {
	{ echo "== $1"; grep -v '^site: \|^hosts: \|^merge: \|^$\| found in \|/site-build/' "$work/log"; echo "exit $2"; } |
		sed "s|$root/||g; s|$dir/||g" >> "$work/messages.got"
}

# For each case, a good app gets one wrong line.
app messages
run_boink check; said 'a good app' $?
# page <case> <markup>: the message about a page with it.
page() {
	printf '%s\n' "$2" > "$dir/Page.boink"
	timeout 60 "$boink" emit "$dir/Page.boink" 2> "$work/log" > "$work/module"
	said "$1" $?
}
page 'a file that is not there' '<img src="node_modules/@acme/icons/son.svg">'
page 'a package that is not there' '<img src="node_modules/@acme/none/sun.svg">'
page 'one that boink would install' '<img src=".boink/node_modules/none/sun.svg">'
page 'a path that is put together' '<img src="node_modules/@acme/icons/{name}.svg">'
page 'the same in a string' '<img src={"node_modules/@acme/icons/${name}.svg"}>'
page 'a directory' '<img src="node_modules/type/css">'
page 'a package' '<img src="node_modules/@acme/icons">'
page 'above the app' '<img src="../node_modules/@acme/icons/sun.svg">'
page 'out of the package' '<img src="node_modules/@acme/icons/%2e%2e/%2e%2e/%2e%2e/app.roc">'
page 'a backslash' '<img src="node_modules\@acme\icons\sun.svg">'
ln -s ../../../app.roc "$dir/node_modules/@acme/icons/link.svg"
page 'a link that leaves the package' '<img src="node_modules/@acme/icons/link.svg">'
echo '@import url(https://example.com/a.css); a { background: url(../../@acme/icons/sun.svg); }' > "$dir/node_modules/type/css/wrong.css"
page 'a stylesheet of a package' "$(sed 's|<main>|<main><link rel="stylesheet" href="node_modules/type/css/wrong.css">|' "$test/app/Page.boink")"
for t in blitz dvui macos android ios; do
	printf '<image src="node_modules/@acme/icons/sun.svg" />\n' > "$dir/Page.boink"
	timeout 60 "$boink" emit "--target=$t" "$dir/Page.boink" > "$work/log" 2>&1
	said "the target $t" $?
done
app package
mkdir "$work/kit"
printf 'package [Badge] {\n\tcore: "../../../packages/core/main.roc",\n\thtml: "../../../packages/html/main.roc",\n}\n' > "$work/kit/main.roc"
printf '<script lang="roc" component>\n</script>\n\n<img src="node_modules/@acme/icons/sun.svg" alt="">\n' > "$work/kit/Badge.boink"
sed -i 's|^	core: |	kit: "../kit/main.roc",\n&|' "$dir/app.roc"
run_boink check; said 'a template of a package' $?
app www
sed -i 's|icons/sun.svg|icons/son.svg|' "$dir/www/index.html"
sed -i 's|dot.svg|dots.svg|' "$dir/www/sub/deep.css"
run_boink check; said 'check: www/' $?
run_boink build; said 'build: www/' $?
[ ! -e "$dir/dist" ] || bad 'a site with a missing file was written'
golden() {
	[ -z "${BLESS:-}" ] || cp "$2" "$test/$1"
	diff -u "$test/$1" "$2" || bad "$1 differs"
}
golden messages.txt "$work/messages.got"

[ -f "$PW" ] || { echo "npm-files: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
run() { timeout 200 node "$@" || fail=1; }
build() { run_boink build || { cat "$work/log"; bad "$dir did not build"; }; }
app site
build
run tests/e2e/npm_files.mjs "$dir/dist"
golden licenses.txt "$dir/dist/npm-licenses.txt"
# A file that no text names is not in the site.
[ -z "$(find "$dir/dist" -name 'package*.json' -o -name 'LICENSE*' -o -name 'node_modules')" ] || bad 'the site has other files of a package'
echo '<!-- new -->' >> "$dir/node_modules/@acme/icons/sun.svg"
before=$(cd "$dir/dist/_boink" && echo sun.*)
build
[ "$before" != "$(cd "$dir/dist/_boink" && echo sun.*)" ] || bad 'a changed file has its old name'
# An app that names no file has no trace of this.
app none
sed -i '/node_modules/d; /Card/d; s|>Type<|>node_modules/@acme/icons/sun.svg<|' "$dir/Page.boink"
rm -r "$dir/www"
build
[ ! -e "$dir/dist/npm-licenses.txt" ] && [ ! -e "$dir/.boink/app/npm-files" ] || bad 'licences of no package'

app single
sed 's|web: .*|web: Web.single("out.html"),|; /plugins: /d; /Markdown/d; /^	md: /d; /BoinkPlugin/d' "$test/routed/Build.roc" > "$dir/Build.roc"
build
run tests/e2e/npm_files.mjs "$dir/out.html"
if [ "$(uname -sm)" = "Linux x86_64" ]; then
	app export routed
	build
	run tests/e2e/npm_files.mjs "$dir/dist" /site
else
	echo "npm-files: no export on this system"
fi
app dev
# With no component in the root, `boink dev` shows an edit of the template without a build.
sed -i '/Card/d' "$dir/Page.boink"
rm "$dir/Card.boink"
run tests/e2e/npm_files_dev.mjs "$boink" "$roc" "$dir" "$port"
[ "$fail" = 1 ] || echo "npm-files: ok"
exit $fail
