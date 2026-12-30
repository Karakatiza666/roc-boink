#!/usr/bin/env bash
# The components of `.js` files (docs/TEMPLATES_DESIGN.md "JavaScript components") in headless Chromium,
# tests/e2e/js_component.mjs: the site of examples/js, and the app tests/boink/js_component/app as a site, as
# a static export with a base path (x86_64 Linux only) and as one file. Then `boink dev` of the example,
# and mutants: each breaks js.js in the built site of the test app, and the checks must fail.
# Usage: scripts/js-component.sh <roc> <port of boink dev>  (BOINK=<boink>)
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root" || exit 1
roc=$1 port=$2
boink=${BOINK:-$root/zig-out/bin/boink}
[ -x "$boink" ] || { echo "js-component: no $boink: run zig build boink first" >&2; exit 1; }
export TMPDIR="$root/.tmp/tmp" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" PW="$root/tools/playwright/node_modules/playwright/index.mjs"
mkdir -p "$TMPDIR"
[ -f "$PW" ] || { echo "js-component: Playwright not found in tools/ (scripts/fetch-tools.sh)" >&2; exit 1; }
work=.tmp/js-component
rm -rf "$work"
fail=0

# app <name> <from> [<the web of Build.roc>]: a copy, as deep as the test app.
app() {
	mkdir -p "$work/$1"
	cp -r "$2" "$work/$1/app"
	rm -rf "$work/$1/app/dist" "$work/$1/app/.boink" "$work/$1/app/site-build"
	sed -i 's|"\.\./\.\./p|"../../../../p|' "$work/$1/app/app.roc"
	[ -z "${3:-}" ] || cat > "$work/$1/app/Build.roc" <<-END
		app [build] {
			pf: platform "../../../../platforms/plugin/main.roc",
			plugin: "../../../../packages/plugin/main.roc",
		}

		import plugin.Build
		import plugin.Web

		build : Build
		build = Build.{ web: $3 }
	END
}
# The check host has the render law.
build() {
	timeout 600 "$boink" build --check --roc="$roc" "$work/$1/app/app.roc" > "$work/$1/log" 2>&1 && return
	echo "js-component: $1 did not build" >&2
	cat "$work/$1/log" >&2
	fail=1
	return 1
}
run() { timeout 200 node "$@" || fail=1; }

app example examples/js
build example && run tests/e2e/js_component.mjs example "$work/example/app/dist"
app site tests/boink/js_component/app
build site && run tests/e2e/js_component.mjs cases "$work/site/app/dist"
app single tests/boink/js_component/app 'Web.single("out.html")'
build single && run tests/e2e/js_component.mjs cases "$work/single/app/out.html"
if [ "$(uname -sm)" = "Linux x86_64" ]; then
	app export tests/boink/js_component/app 'Web.site("dist").base("/site").export({})'
	build export && run tests/e2e/js_component.mjs cases "$work/export/app/dist" /site
	# With `.export` a build can say that only the pages are new.
	app dev-export examples/js 'Web.site("dist").export({})'
	run tests/e2e/js_component_dev.mjs "$boink" "$roc" "$work/dev-export/app" "$port"
else
	echo "js-component: no export on this system"
fi
app dev examples/js
run tests/e2e/js_component_dev.mjs "$boink" "$roc" "$work/dev/app" "$port"

# mutant <what> <from> <to> [<app of the test> <its build> <its file with js.js>]
mutant() {
	local test=${4:-cases} dist="$work/${5:-site/app/dist}" js log="$work/mutant.log"
	js=$(echo "$dist"${6-/_boink/js.*.js})
	cp "$js" "$work/js.js"
	if ! node -e 'const fs = require("fs"), [f, a, b] = process.argv.slice(1), t = fs.readFileSync(f, "utf8"); if (t.split(a).length !== 2) process.exit(1); fs.writeFileSync(f, t.replace(a, () => b));' "$js" "$2" "$3"; then
		echo "FAIL mutant ($1): its text is not one time in js.js"
		fail=1
	elif FIRST=1 timeout 200 node tests/e2e/js_component.mjs "$test" "$dist" > "$log" 2>&1; then
		echo "FAIL mutant ($1) lives"
		fail=1
	elif ! grep -q "^FAIL $test:" "$log"; then
		echo "FAIL mutant ($1): no check failed"
		cat "$log"
		fail=1
	else
		echo "PASS mutant ($1): $(grep -m1 '^FAIL' "$log")"
	fi
	cp "$work/js.js" "$js"
}
if [ $fail = 0 ]; then
	mutant 'a file loads two times' 'if (!loads.has(id)) ' '' cases single/app/out.html ''
	mutant 'no word about a tag that nothing defines' 'if (!customElements.get(el.localName)) ' 'if (false) '
	mutant 'the elements of the first page are not seen' 'find(root);
}' '}' example example/app/dist
	mutant 'elements that a handler makes are not seen' 'c.addedNodes.forEach(find)' '0'
	mutant 'a move ends the instance' 'queueMicrotask(() => {' '(f => f())(() => {'
	mutant 'an update with equal props' 'run.shown !== this.#props' 'true'
	mutant 'no update' 'run.glue.update?.(run.shown)' '0'
	mutant 'an element that left while the file loaded starts' 'if (this.#run !== run) return;
      this.#try' 'this.#try'
	mutant 'a promise is taken' "typeof glue.then === 'function'" 'false'
	mutant 'a send after the end is taken' 'if (this.#run !== run) return;
      this.#wire' 'this.#wire'
	mutant 'one value of a send only' ".join('\\n')" "[0]"
	mutant 'no handler of a sent name' 'this.dispatchEvent(new Event(`js-' '(new Event(`js-' 
	mutant 'a failed component starts again' 'this.#failed = true;' ''
	mutant 'the content stays hidden after an error' "this.#slot.name = '';" ''
	mutant 'no destroy' 'run.glue?.destroy?.();' ''
	mutant 'the node stays' 'run.node.remove();' ''
fi
exit $fail
