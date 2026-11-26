#!/usr/bin/env bash
# The web spec runner's gate (docs/BOINK_SPECS.md 6.1, step SP2): each spec below runs on the
# native runner (TestHost, `roc test` of its app) and on the web runner (tests/spec/web.roc,
# headless Chromium on the check host), and the two lists of verdict lines must be equal up to
# each line's ` # ` (BOINK_SPECS 3.4: the reason after it is the runner's own words).
# Then two mutants must fail the same compare: the web runner without the `#app` scope of its
# locators (the counter's `css "div"` then also matches `<div id="app">`), and the web runner
# without the test clock (platforms/web/www/test-clock.js; the `advance` steps then fail).
#
# Usage: scripts/spec-web.sh <roc> <opt> <port> [--no-mutant]. Run from the repo root after
# `zig build host` (zig build spec-web does both). Work files: .tmp/spec-web/.
# The native lines: the app's `expect` prints them only when the spec fails, so the script runs
# a copy of the app (in .tmp/spec-web/native/, beside links to the packages it imports) whose
# expect always prints them (`dbg`), and reads them from `roc test`.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3 mutant=1
[ "${4:-}" = --no-mutant ] && mutant=0
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
specs=(examples/counter/specs/counter.scm tests/spec/specs/locators.scm tests/spec/specs/steps.scm)
work=$root/.tmp/spec-web
rm -rf "$work"
mkdir -p "$work/native" "$work/out"
pw="$root/tools/playwright/node_modules/.bin"
[ -x "$pw/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$port"

# The app of a spec: its `(setup (app "PATH"))`.
app_of() { sed -n 's/.*(app "\([^"]*\)".*/\1/p' "$1" | head -1; }

# Native lines: a copy of the app beside links to the files around it (the packages and the
# spec it imports by relative paths) prints the report in its expect, passing or not.
for d in "$root"/*/; do ln -s "$d" "$work/native/$(basename "$d")"; done
rm "$work/native/examples" "$work/native/tests"
for s in "${specs[@]}"; do
	src=$(app_of "$s")
	name=$(basename "$s" .scm)
	app=$(basename "${src%/app.roc}" .roc)
	log=$work/out/$app.native.log
	if [ ! -f "$log" ]; then
		dir=$(dirname "$src")
		case $dir in examples | examples/* | tests/*) ;; *) echo "spec-web: $s: app $src is not under examples/ or tests/" >&2; exit 1 ;; esac
		mkdir -p "$work/native/$dir"
		for f in "$dir"/*; do [ -e "$work/native/$f" ] || [ "$f" = "$src" ] || ln -s "$root/$f" "$work/native/$f"; done
		python3 -I - "$src" "$work/native/$src" <<-'PY' || exit 1
			import sys
			s = open(sys.argv[1]).read()
			old = "if !report.ok {"
			assert s.count(old) == 1, sys.argv[1] + ": no `if !report.ok {` in its spec expect"
			open(sys.argv[2], "w").write(s.replace(old, "if Bool.True {"))
		PY
		"$roc" test "$work/native/$src" >"$log" 2>&1
	fi
	# The dbg output of each spec is its report as a Roc string: `[dbg] "`, the lines (a
	# quote and a backslash escaped), and a closing `"`. This spec's starts with its test line.
	node -e '
		const [file, scm] = process.argv.slice(1);
		const fs = require("fs");
		const name = /\(test\s+("(?:[^"\\]|\\.)*")/.exec(fs.readFileSync(scm, "utf8"));
		const log = fs.readFileSync(file, "utf8");
		const at = name ? log.indexOf("[dbg] \"test " + name[1].replace(/["\\]/g, "\\$&")) : -1;
		if (at < 0) process.exit(1);
		const body = log.slice(at + 7);
		const end = body.indexOf("\n\"\n");
		if (end < 0) process.exit(1);
		process.stdout.write(body.slice(0, end + 1).replace(/\\(.)/g, "$1"));
	' "$log" "$s" >"$work/out/$name.native" || {
		cat "$log" >&2
		echo "spec-web: $s: no native verdict lines in the roc test output" >&2
		exit 1
	}
done

# The apps on the check host, and the dev server.
for src in $(for s in "${specs[@]}"; do app_of "$s"; done | sort -u); do
	app=$(basename "${src%/app.roc}" .roc)
	# The check flavor, built here, so the gate needs only the host (zig build host).
	scripts/roc-build-app.sh "$roc" "$opt" "$src" "build/$opt/$app.wasm" || exit 1
done
node platforms/web/www/serve.mjs "$port" "$opt" >"$work/out/serve.log" 2>&1 &
server=$!
trap 'kill $server 2>/dev/null || true' EXIT
for _ in $(seq 100); do
	curl -sf -o /dev/null "$JOY_E2E_URL/counter/" && break
	kill -0 $server 2>/dev/null || { echo "spec-web: the dev server exited (port $port in use?)" >&2; exit 1; }
	sleep 0.1
done

# Build a web runner from tests/spec/ (or a copy of it at the same depth) and run every spec.
# The whole run has a time limit; a step waits at most 5 s for an element.
web() {
	local dir=$1 out=$2
	rm -f "$out.bin"
	# roc exits 2 on a warning (roc-playwright 0.15.1 has one), so the binary decides.
	"$roc" build --output="$out.bin" "$dir/web.roc" >"$out.build" 2>&1
	[ -x "$out.bin" ] || { cat "$out.build" >&2; return 2; }
	timeout 300 "$out.bin" "${specs[@]}" >"$out" 2>"$out.err"
}

# The lines of one spec in a runner's output: from its `test` line to its last line.
part() { awk -v h="$1" '$0 == h { on = 1 } on { print } on && /^(passed |failed at step |error )/ { exit }' "$2"; }

# Equal up to each line's ` # `.
same() {
	local name=$1 web=$2
	diff <(sed 's/ # .*//' "$work/out/$name.native") <(sed 's/ # .*//' "$web")
}

web tests/spec "$work/out/web"
rc=$?
[ $rc -le 1 ] || { cat "$work/out/web.err" "$work/out/web" >&2 2>/dev/null; echo "spec-web: the web runner did not run (exit $rc)" >&2; exit 1; }
bad=0
for s in "${specs[@]}"; do
	name=$(basename "$s" .scm)
	# The web runner prints the specs one after the other; each starts with its `test` line.
	head=$(head -1 "$work/out/$name.native")
	part "$head" "$work/out/web" >"$work/out/$name.web"
	if same "$name" "$work/out/$name.web"; then
		echo "spec-web: $s: web = native ($(tail -1 "$work/out/$name.web"))"
	else
		echo "spec-web: $s: the web verdict lines differ from the native ones (< native, > web)" >&2
		bad=1
	fi
done
[ $bad = 0 ] && [ $rc = 0 ] || { echo "spec-web: FAIL" >&2; exit 1; }

# The mutants: a copy of the web runner with one change must fail the compare of one spec.
# mutant NAME OLD NEW SPEC: NAME for the messages, OLD to NEW in web.roc (once).
mutant() {
	local what=$1 old=$2 new=$3 spec=$4 name m=$work/mutant-$5
	mkdir -p "$m/tests/spec"
	ln -s "$root/packages" "$m/packages"
	cp tests/spec/web.roc tests/spec/Missing.roc "$m/tests/spec/"
	python3 -I - "$m/tests/spec/web.roc" "$old" "$new" <<-'PY' || exit 1
		import sys
		p, old, new = sys.argv[1:]
		s = open(p).read()
		assert s.count(old) == 1, "the mutant does not apply (web.roc changed): " + old
		open(p, "w").write(s.replace(old, new))
	PY
	web "$m/tests/spec" "$work/out/mutant-$5"
	[ $? -le 1 ] || { cat "$work/out/mutant-$5.err" >&2; echo "spec-web: the mutant runner ($what) did not run" >&2; exit 1; }
	name=$(basename "$spec" .scm)
	part "$(head -1 "$work/out/$name.native")" "$work/out/mutant-$5" >"$work/out/$name.mutant-$5"
	if same "$name" "$work/out/$name.mutant-$5" >/dev/null; then
		echo "spec-web: the mutant ($what) was not killed" >&2
		exit 1
	fi
	echo "spec-web: mutant ($what) killed: $(grep -m1 '^fail ' "$work/out/$name.mutant-$5" | sed 's/ # .*//')"
}
if [ $mutant = 1 ]; then
	# No `#app` scope in the locators: the counter's `css "div"` also matches `<div id="app">`.
	mutant 'no #app scope' 'Css(s) => "#app >> css=${s}"' 'Css(s) => "css=${s}"' "${specs[0]}" scope
	# No test clock: the page URL has no `manual-time`, so serve.mjs does not put
	# test-clock.js in the page, and the `advance` steps of locators.scm fail.
	mutant 'no test clock' '/?manual-time"' '/"' tests/spec/specs/locators.scm clock
fi
echo "spec-web: ok"
