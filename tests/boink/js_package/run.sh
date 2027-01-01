#!/usr/bin/env bash
# The JS components of Boink packages (web-tooling 3.2.4, WT-P2): two local packages, `charts` and
# `maps`, each with a `Chart.js` and a template that shows it, in one web app. The build puts both
# files into the site under their own names (`_pkg-charts-Chart.<hash>.js`, `_pkg-maps-Chart.<hash>.js`), apart from the
# `charts/Chart.js` of the app (`charts-Chart.<hash>.js`), and the
# boot loads each by its mark; with `JS_PACKAGE_BROWSER=1` headless Chromium shows both
# (tests/e2e/js_package.mjs), in the site and in `boink dev` (`_boink/js/_pkg-<key>-Chart.js`).
# Then the errors: a package template that imports a file the package does not have gives JS
# MISSING at the import line, and a package's JS file that imports an npm package the app did not
# install gives NPM DEP.
# Usage: run.sh <boink> <roc> <work dir> [<port of boink dev, 8900-8999>]
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2 work=$3 port=${4:-8951}
repo=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
export PLAYWRIGHT_BROWSERS_PATH="$repo/tools/ms-playwright" PW="$repo/tools/playwright/node_modules/playwright/index.mjs"
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
rel() { realpath --relative-to="$1" "$repo/$2"; }

# package NAME TEMPLATE: a local package with one component template that shows its `Chart.js`,
# which writes "NAME chart" into its element.
package() {
	local d=$work/$1 t=$2
	mkdir -p "$d"
	printf 'package [%s] {\n\tcore: "%s",\n\thtml: "%s",\n}\n' "$t" "$(rel "$d" packages/core/main.roc)" "$(rel "$d" packages/html/main.roc)" > "$d/main.roc"
	cat > "$d/$t.boink" <<-'T'
		<script lang="roc" component>
		import Chart

		Binds : {}
		</script>

		<Chart />
	T
	printf 'export default (node) => {\n  node.textContent = "%s chart";\n  return {};\n};\n' "$1" > "$d/Chart.js"
}
package charts Bars
package maps Map

app=$work/app
mkdir -p "$app"
cat > "$app/app.roc" <<A
app [Model, main] {
	pf: platform "$(rel "$app" platforms/web/main.roc)",
	core: "$(rel "$app" packages/core/main.roc)",
	html: "$(rel "$app" packages/html/main.roc)",
	charts: "../charts/main.roc",
	maps: "../maps/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Page

Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
A
# A directory of the app with the name of a package.
mkdir -p "$app/charts"
printf 'export default (node) => {\n  node.textContent = "own chart";\n  return {};\n};\n' > "$app/charts/Chart.js"
cat > "$app/Page.boink" <<'T'
<script lang="roc">
import core.Ctx
import charts.Bars
import maps.Map
import /charts/Chart as Own

Model : { n : U64 }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0 }
</script>

<main>
	<section id="charts"><Bars /></section>
	<section id="maps"><Map /></section>
	<section id="own"><Own /></section>
</main>
T

ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }

# The site has both files, each under its package's name, and the boot names both marks.
if (cd "$app" && timeout 600 "$boink" build --check --roc="$roc" app.roc > "$work/build.log" 2>&1); then
	ok "build of an app with two packages that have a Chart.js each"
	for row in "charts _pkg/charts" "maps _pkg/maps" "own charts"; do
		read -r k dir <<< "$row"
		name=${dir//\//-}-Chart
		f=$(cd "$app/dist/_boink" && ls "$name".*.js 2>/dev/null | head -1)
		if [ -n "$f" ] && grep -q "$k chart" "$app/dist/_boink/$f"; then ok "the site has $f"; else bad "no $name.<hash>.js with the text of $k in the site"; fi
		if grep -rqF "'boink:js/$dir/Chart.js'" "$app/dist/_boink/boot.js" "$app/dist/index.html" 2>/dev/null; then ok "the boot loads boink:js/$dir/Chart.js"; else bad "the boot does not name boink:js/$dir/Chart.js"; fi
	done
	[ -f "$app/.boink/app/_pkg/charts/Chart.js" ] && ok "the package copy has Chart.js" || bad "no Chart.js in the copy of charts"
	if [ -n "${JS_PACKAGE_BROWSER:-}" ]; then
		timeout 200 node "$repo/tests/e2e/js_package.mjs" site "$app/dist" || fail=1
		timeout 300 node "$repo/tests/e2e/js_package.mjs" dev "$app" "$boink" "$roc" "$port" || fail=1
	fi
else
	bad "build of an app with two packages:"; tail -40 "$work/build.log"
fi

# check: boink check in the app; sets $got and $status.
check() {
	got=$(cd "$app" && timeout 600 "$boink" check --roc="$roc" app.roc 2>&1)
	status=$?
}
# expect NAME TEXT: the last check failed and said TEXT.
expect() {
	if [ "$status" -ne 0 ] && printf '%s\n' "$got" | grep -qF -- "$2"; then ok "$1"; else
		echo "FAIL $1: exit $status, want '$2' in:"; printf '%s\n' "$got" | head -30; fail=1
	fi
}

# JS MISSING: the template of a package imports a module that is no file of the package.
cp "$work/charts/Bars.boink" "$work/Bars.boink"
sed -i 's/^import Chart$/import Chart\nimport Spark/' "$work/charts/Bars.boink"
check
expect "JS MISSING for a file that the package does not have" "JS MISSING"
expect "JS MISSING is at the import line of the package template" "Bars.boink:3:1"
cp "$work/Bars.boink" "$work/charts/Bars.boink"

# NPM DEP: a package's JS file imports an npm package that the app did not install. esbuild in the
# app's node_modules (a copy: boink starts no program outside the app) bundles it.
es=${ESBUILD_DIR:-$repo/site/node_modules}
if [ -x "$es/@esbuild/linux-x64/bin/esbuild" ]; then
	mkdir -p "$app/node_modules/@esbuild"
	cp -r "$es/esbuild" "$app/node_modules/"
	cp -r "$es/@esbuild/linux-x64" "$app/node_modules/@esbuild/"
	printf "import uPlot from 'uplot';\nexport default (node) => { node.textContent = String(uPlot); return {}; };\n" > "$work/maps/Chart.js"
	got=$(cd "$app" && timeout 600 "$boink" build --check --roc="$roc" app.roc 2>&1); status=$?
	expect "NPM DEP for an npm package of a package's JS file" "NPM DEP"
	expect "NPM DEP names the file, the package and the npm package" '`Chart.js` of the package `maps` imports `uplot`.'
	# Bundled: a package's file imports a file of its package. Both packages' entries go through
	# esbuild, each under its own name, in the site and in `boink dev`.
	printf "import { text } from './text.js';\nexport default (node) => { node.textContent = text; return {}; };\n" > "$work/maps/Chart.js"
	printf "export const text = 'maps chart';\n" > "$work/maps/text.js"
	if (cd "$app" && timeout 600 "$boink" build --check --roc="$roc" app.roc > "$work/build2.log" 2>&1); then
		ok "build with esbuild of two packages' Chart.js"
		for k in charts maps; do
			ls "$app/dist/_boink/_pkg-$k"-Chart.*.js > /dev/null 2>&1 && ok "the bundled site has _pkg-$k-Chart.<hash>.js" || bad "no _pkg-$k-Chart.<hash>.js in the bundled site"
		done
		if [ -n "${JS_PACKAGE_BROWSER:-}" ]; then
			timeout 200 node "$repo/tests/e2e/js_package.mjs" site "$app/dist" || fail=1
			timeout 300 node "$repo/tests/e2e/js_package.mjs" dev "$app" "$boink" "$roc" "$port" || fail=1
		fi
	else
		bad "build with esbuild:"; tail -40 "$work/build2.log"
	fi
else
	bad "no esbuild in $es (ESBUILD_DIR) for the NPM DEP and bundle cases"
fi

exit $fail
