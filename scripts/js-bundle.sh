#!/usr/bin/env bash
# The bundle of component files that import packages (zig/boink/src/bundle.zig). The app is
# tests/js_bundle/app, its packages are tests/js_bundle/packages, and nothing comes from the network.
#   1. The messages: no esbuild, a link that leaves the app, a wrong import. tests/js_bundle/messages.txt
#      has what boink says (BLESS=1 writes it).
#   2. The app in headless Chromium (tests/e2e/js_bundle.mjs): a site, a static export with a base path
#      (x86_64 Linux only), one file, and `boink dev`.
# `node`, `npm`, `npx` and `esbuild` on the PATH of boink are programs that record a call, and no call may come.
# The esbuild of the app is a copy of the one of site/ or editors/vscode/ (`npm ci --ignore-scripts` there), or
# of ESBUILD_MODULES=<a node_modules>. Without one, only the messages that need no esbuild are checked.
# Usage: scripts/js-bundle.sh <roc> <port of boink dev>  (BOINK=<boink>)
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
roc=$1 port=$2
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "js-bundle: no $boink: run zig build boink first" >&2; exit 1; }
export TMPDIR="$root/.tmp/tmp" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" PW="$root/tools/playwright/node_modules/playwright/index.mjs"
test=tests/js_bundle work=.tmp/js-bundle
rm -rf .tmp/js-bundle
mkdir -p "$TMPDIR" "$work/bin"
fail=0
bad() { echo "FAIL js-bundle: $*"; fail=1; }

modules=
for m in "${ESBUILD_MODULES:-}" site/node_modules editors/vscode/node_modules; do
	[ -n "$m" ] && [ -d "$m/esbuild" ] && [ -d "$m/@esbuild" ] && { modules=$m; break; }
done
for p in node npm npx esbuild; do
	printf '#!/bin/bash\necho "%s $*" >> "%s"\nexit 1\n' "$p" "$root/$work/called" > "$work/bin/$p"
	chmod +x "$work/bin/$p"
done

# start_app <name>: the directory of a new app, as deep as the original.
start_app() {
	dir=$work/$1/x/app
	mkdir -p "$dir"
	sed 's|"\.\./\.\./\.\./p|"../../../../../p|' "$test/app/app.roc" > "$dir/app.roc"
}
# app <name>: a copy of the app with its packages.
app() {
	start_app "$1"
	cp -r "$test/app/lib" "$test"/app/*.{boink,js,ts} "$dir/"
	cp -r "$test/packages" "$dir/node_modules"
	mkdir "$dir/node_modules/.bin"
	cp "$work/bin/esbuild" "$dir/node_modules/.bin/esbuild"
}
add_esbuild() {
	mkdir "$dir/node_modules/@esbuild"
	cp -r "$modules/esbuild" "$dir/node_modules/"
	cp -r "$modules"/@esbuild/* "$dir/node_modules/@esbuild/"
}
web() {
	cat > "$dir/Build.roc" <<-END
		app [build] {
			pf: platform "../../../../../platforms/plugin/main.roc",
			plugin: "../../../../../packages/plugin/main.roc",
		}

		import plugin.Build
		import plugin.Web

		build : Build
		build = Build.{ web: $1 }
	END
}
run_boink() { PATH="$root/$work/bin:$PATH" timeout 600 "$boink" "$1" --roc="$roc" "${@:2}" "$dir/app.roc" > "$work/log" 2>&1; }
# says <case> <build or check>: the messages of boink and its exit code, for messages.txt.
says() {
	run_boink "$2"
	local code=$?
	{ echo "== $1"; grep -v '^site: \|^hosts: \|^merge: \|^$\| found in \|/site-build/' "$work/log"; echo "exit $code"; } |
		sed "s|$root/||g; s|@esbuild/[a-z0-9]*-[a-z0-9]*/|@esbuild/<system>/|g" >> "$work/messages.got"
}

app messages
says 'no esbuild' build
touch "$dir/pnpm-lock.yaml"
says 'no esbuild, with the lock file of pnpm' build
rm "${dir:?}/pnpm-lock.yaml"
echo '{ "devDependencies": { "esbuild": "1" } }' > "$dir/package.json"
says 'package.json has esbuild, and it is not installed' build
rm "${dir:?}/package.json"
mkdir "$dir/node_modules/esbuild"
says 'esbuild without its program' build
rmdir "$dir/node_modules/esbuild"
mkdir -p "$work/outside/esbuild"
ln -s "$root/$work/outside/esbuild" "$dir/node_modules/esbuild"
says 'esbuild is a link that leaves the app' build
rm "${dir:?}/node_modules/esbuild"
says 'check without esbuild' check
# An app whose component files import nothing needs no esbuild.
start_app plain
cp "$test/app/Plain.js" "$dir/"
sed '/import .*\(Lines\|Twin\|Late\|LibPlain\)$/d; /<\(Lines\|Twin\|Late\|LibPlain\) /d; /{[#/]if/d' "$test/app/Page.boink" > "$dir/Page.boink"
says 'no import: no esbuild' build
[ -n "$(ls "$dir"/dist/_boink/Plain.*.js)" ] || bad 'no Plain.js in the site'
[ ! -e "$dir/dist/npm-licenses.txt" ] || bad 'licences of no package'

if [ -z "$modules" ]; then
	echo "SKIP js-bundle: no esbuild (npm ci --ignore-scripts in site/): only the messages that need none"
	head -n "$(wc -l < "$work/messages.got")" "$test/messages.txt" > "$work/messages.want"
	diff -u "$work/messages.want" "$work/messages.got" || bad 'the messages differ'
	exit $fail
fi

app wrong
add_esbuild
# wrong <case> <build or check> <line>: the messages with <line> at the top of Lines.js.
wrong() {
	{ printf '%s\n' "$3"; cat "$test/app/Lines.js"; } > "$dir/Lines.js"
	says "$1" "$2"
}
wrong 'a package that is not installed' build "import x from '@acme/none/x.js';"
wrong 'check finds it too' check "import x from '@acme/none/x.js';"
wrong 'a path that the package does not have' build "import '@acme/lines/none.css';"
wrong 'a file that is not there' build "import './lib/none.js';"
wrong 'a module of Node.js' build "import 'node:fs';"
wrong 'a name that the package does not export' build "import { none } from '@acme/lines'; none();"
wrong 'a syntax error' build 'const a = ;'
cp "$test/app/Lines.js" "$dir/Lines.js"
says 'the package without a licence file' build
says 'check of a good app' check
program=$(cd "$dir" && echo node_modules/@esbuild/*/bin/esbuild)
mv "$dir/$program" "$work/outside/esbuild-program"
ln -s "$root/$work/outside/esbuild-program" "$dir/$program"
says 'the program of esbuild is a link that leaves the app' build
[ -z "${BLESS:-}" ] || cp "$work/messages.got" "$test/messages.txt"
diff -u "$test/messages.txt" "$work/messages.got" || bad 'the messages differ'

[ -f "$PW" ] || { echo "js-bundle: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
run() { timeout 200 node "$@" || fail=1; }
# site <name> <the web of Build.roc> <what of the app the browser gets> [<base>]
site() {
	app "$1"
	add_esbuild
	web "$2"
	run_boink build --check || { cat "$work/log"; bad "$1 did not build"; return; }
	run tests/e2e/js_bundle.mjs "$dir/$3" ${4:-}
}
site site 'Web.site("dist")' dist
diff -u - "$dir/dist/npm-licenses.txt" <<-'END' || bad 'npm-licenses.txt differs'
	@acme/lines 1.2.3
	License: MIT

	The licence of @acme/lines. </script><b id="broken">

	----------------------------------------

	bare 0.1.0
	License: not given
END
ls "$dir/.boink/app" | grep bundle && bad 'work files of the bundle are left'
# pnpm: the package is a link inside the app, and the program is beside its real directory.
nm=$dir/node_modules store=$dir/node_modules/.pnpm/esbuild@1/node_modules
mkdir -p "$store" && mv "$nm/esbuild" "$nm/@esbuild" "$store/" && ln -s .pnpm/esbuild@1/node_modules/esbuild "$nm/esbuild"
run_boink build || { cat "$work/log"; bad 'the directories of pnpm'; }
# The component must wait for its stylesheet.
sed -i "s/await css(/css(/" "$work"/site/x/app/dist/_boink/boot.js
if timeout 200 node tests/e2e/js_bundle.mjs "$work/site/x/app/dist" > "$work/mutant.log" 2>&1 || ! grep -q '^FAIL js_bundle: the stylesheet has its effect' "$work/mutant.log"; then
	cat "$work/mutant.log"
	bad 'the mutant without the wait for a stylesheet lives'
fi
site single 'Web.single("out.html")' out.html
if [ "$(uname -sm)" = "Linux x86_64" ]; then
	site export 'Web.site("dist").base("/site").export({})' dist /site
else
	echo "js-bundle: no export on this system"
fi
app dev
add_esbuild
PATH_OF_BOINK="$root/$work/bin:$PATH" run tests/e2e/js_bundle_dev.mjs "$boink" "$roc" "$dir" "$port"
[ ! -e "$work/called" ] || bad "boink started a program of the PATH: $(cat "$work/called")"
exit $fail
