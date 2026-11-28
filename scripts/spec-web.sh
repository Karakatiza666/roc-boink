#!/usr/bin/env bash
# The web spec runner's gate (docs/BOINK_SPECS.md 6.1, steps SP2 and SP2b): each spec below runs
# on the web runner (tests/spec/web.roc, headless Chromium on the check host), and its verdict
# lines must equal the spec's golden (DIR/NAME.verdict, or DIR/NAME.web.verdict where the web
# runner refuses the spec), the same goldens as the native runner's (zig build spec-native):
# scripts/spec-verdict.sh compares up to each line's ` # ` (BOINK_SPECS 3.4).
# Then mutants must fail the compare: the web runner without the `#app` scope of its locators
# (the counter's `css "div"` then also matches `<div id="app">`), the web runner without the
# test clock (platforms/web/www/test-clock.js; the `advance` steps then fail), a web refusal
# removed from `Step.refusal` (the fetch spec then runs on the web and fails), and a changed
# golden line. The typed parity checks (BOINK_SPECS 6.5, SP3e: tests/parity/specs) have their
# own mutants: the Playwright calls of Missing.roc that send nothing (`size` then fails), the
# test clock without its seek, its frame count or its pending frames (served by a second
# server whose platforms/web/www has the mutant test-clock.js), and the app mutants of
# scripts/spec-parity-mutants.txt (the mutant wasm on that second server), each killed at the
# typed check it names.
#
# Usage: scripts/spec-web.sh <roc> <opt> <port> [--no-mutant]. Run from the repo root after
# `zig build host` (zig build spec-web does both). Work files: .tmp/spec-web/.
# BLESS=1 writes the goldens from the web lines (scripts/spec-verdict.sh), with no mutant.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3 mutant=1
[ "${4:-}" = --no-mutant ] && mutant=0
cd "$root" || exit 2
scripts/free-port.sh --check "$port" 1 || exit 1
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
specs=(examples/counter/specs/counter.scm tests/spec/specs/locators.scm tests/spec/specs/steps.scm tests/spec/specs/fields.scm tests/spec/specs/timers.scm examples/fetch/specs/fetch.scm examples/ports/specs/ports.scm tests/parity/specs/*.scm)
[ -n "${BLESS:-}" ] && mutant=0
work=$root/.tmp/spec-web
rm -rf "$work"
mkdir -p "$work/out"
pw="$root/tools/playwright/node_modules/.bin"
[ -x "$pw/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$port"

# The app of a spec: its `(setup (app "PATH"))` of the html vocabulary (not a `dvui` one).
app_of() { grep -o '(app "[^"]*"[^)]*)' "$1" | grep -v ' dvui *)$' | sed 's/^(app "\([^"]*\)".*/\1/' | head -1; }

# The apps on the check host, and the dev server.
# A spec the web runner refuses (a NAME.web.verdict) opens no page, so its app is not built.
for src in $(for s in "${specs[@]}"; do [ -f "${s%.scm}.web.verdict" ] || app_of "$s"; done | sort -u); do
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
	shift 2
	[ $# -gt 0 ] || set -- "${specs[@]}"
	rm -f "$out.bin"
	# roc exits 2 on a warning (roc-playwright 0.15.1 has one), so the binary decides.
	"$roc" build --output="$out.bin" "$dir/web.roc" >"$out.build" 2>&1
	[ -x "$out.bin" ] || { cat "$out.build" >&2; return 2; }
	timeout 300 "$out.bin" "$@" >"$out" 2>"$out.err"
}

# The lines of one spec in a runner's output: from its `test` line to its last line.
part() { awk -v h="$1" '$0 == h { on = 1 } on { print } on && /^(passed |failed at step |error )/ { exit }' "$2"; }

# The `test` line of a spec: `test "NAME"` from its `(test "NAME"` (a name with no escapes).
head_of() { grep -m1 -o '(test "[^"]*"' "$1" | sed 's/^(//'; }

web tests/spec "$work/out/web"
rc=$?
[ $rc -le 1 ] || { cat "$work/out/web.err" "$work/out/web" >&2 2>/dev/null; echo "spec-web: the web runner did not run (exit $rc)" >&2; exit 1; }
bad=0
for s in "${specs[@]}"; do
	name=$(basename "$s" .scm)
	# The web runner prints the specs one after the other; each starts with its `test` line.
	part "$(head_of "$s")" "$work/out/web" >"$work/out/$name.web"
	if scripts/spec-verdict.sh web "$s" "$work/out/$name.web"; then
		echo "spec-web: $s ok ($(tail -1 "$work/out/$name.web"))"
	else
		bad=1
	fi
done
# Exit 1 is a failed or refused spec, which its golden may expect.
[ $bad = 0 ] || { echo "spec-web: FAIL" >&2; exit 1; }

# The mutants: a copy of the web runner (tests/spec/ and packages/spec/) with one change must
# fail the compare of one spec. mutant NAME FILE OLD NEW SPEC KEY: NAME for the messages, OLD to
# NEW in FILE (once; tests/spec/web.roc or packages/spec/Step.roc), KEY names the work files.
mutant() {
	local what=$1 file=$2 old=$3 new=$4 spec=$5 key=$6 name m=$work/mutant-$6
	mkdir -p "$m/tests/spec" "$m/packages"
	for d in packages/*/; do ln -s "$root/$d" "$m/packages/$(basename "$d")"; done
	rm "$m/packages/spec"
	cp -r packages/spec "$m/packages/spec"
	cp tests/spec/web.roc tests/spec/Missing.roc "$m/tests/spec/"
	python3 -I - "$m/$file" "$old" "$new" <<-'PY' || exit 1
		import sys
		p, old, new = sys.argv[1:]
		s = open(p).read()
		assert s.count(old) == 1, "the mutant does not apply (" + p + " changed): " + old
		open(p, "w").write(s.replace(old, new))
	PY
	web "$m/tests/spec" "$work/out/mutant-$key" "$spec"
	[ $? -le 1 ] || { cat "$work/out/mutant-$key.err" >&2; echo "spec-web: the mutant runner ($what) did not run" >&2; exit 1; }
	name=$(basename "$spec" .scm)
	part "$(head_of "$spec")" "$work/out/mutant-$key" >"$work/out/$name.mutant-$key"
	if scripts/spec-verdict.sh web "$spec" "$work/out/$name.mutant-$key" 2>/dev/null; then
		echo "spec-web: the mutant ($what) was not killed" >&2
		exit 1
	fi
	echo "spec-web: mutant ($what) killed: $(grep -m1 -E '^(fail|error) ' "$work/out/$name.mutant-$key" | sed 's/ # .*//')"
}
if [ $mutant = 1 ]; then
	# No `#app` scope in the locators: the counter's `css "div"` also matches `<div id="app">`.
	mutant 'no #app scope' tests/spec/web.roc 'Css(s) => "#app >> css=${s}"' 'Css(s) => "css=${s}"' "${specs[0]}" scope
	# No test clock: the page URL has no `manual-time`, so serve.mjs does not put
	# test-clock.js in the page, and the `advance` steps of locators.scm fail.
	mutant 'no test clock' tests/spec/web.roc '/?manual-time&bare"' '/?bare"' tests/spec/specs/locators.scm clock
	# The web refusal of HTTP stubs gone from Step.refusal: the fetch spec is no longer refused
	# as its golden says (the runner opens its page, which this gate does not build or serve).
	mutant 'no web refusal of HTTP stubs' packages/spec/Step.roc '(Web, StubHttp(_)) | (Web, StubHttpReject(_)) | (Web, RunEffect(_)) | (Web, ExpectPendingEffects(_)) => Ok("HTTP stubs come with SP5 (roc-playwright with_routes!)")' '' examples/fetch/specs/fetch.scm refusal
	# A changed golden line: the counter's web lines against its golden with line 2 changed.
	sed '2s/$/ (mutant)/' "${specs[0]%.scm}.verdict" >"$work/out/mutant.verdict"
	if scripts/spec-verdict.sh web "${specs[0]}" "$work/out/counter.web" "$work/out/mutant.verdict" 2>/dev/null; then
		echo "spec-web: the mutant (a changed golden line) was not killed" >&2
		exit 1
	fi
	echo "spec-web: mutant (a changed golden line of ${specs[0]}) killed"
	# SP3e: the Playwright calls that roc-playwright has no function for send nothing, so the
	# viewport stays and the `size` step's wait fails.
	mutant 'the Playwright calls of Missing.roc send nothing' tests/spec/Missing.roc 'write!(frame).map_err(Str.inspect)' 'Ok({})' tests/parity/specs/frame_tween.scm calls

	# served_mutant WHAT SPEC CHECK FILE OLD NEW: the runner built above, on a second server
	# whose tree links the real one's files but FILE with OLD made NEW (once):
	# platforms/web/www/test-clock.js, or the spec's app (built to its wasm), must fail SPEC
	# first at a CHECK step.
	served_mutant() {
		local what=$1 spec=$2 check=$3 file=$4 old=$5 new=$6 name m port2 srv rc
		name=$(basename "$spec" .scm)
		m=$work/served-$name
		rm -rf "$m"
		mkdir -p "$m/platforms/web/www" "$m/build/$opt" "$m/src"
		ln -s "$root/examples" "$m/examples"
		for f in platforms/web/www/* "build/$opt"/*; do ln -s "$root/$f" "$m/$f"; done
		ln -s "$root/packages" "$m/src/packages"
		ln -s "$root/platforms" "$m/src/platforms"
		case $file in
			platforms/web/www/*) dst=$m/$file ;;
			*)
				mkdir -p "$m/src/$(dirname "$file")"
				dst=$m/src/$file
				# The app's own files beside it (an imported stylesheet, its modules).
				for f in "$(dirname "$file")"/*; do [ "$f" = "$file" ] || ln -s "$root/$f" "$m/src/$f"; done
				;;
		esac
		rm -f "$dst"
		python3 -I - "$file" "$dst" "$old" "$new" <<-'PY' || exit 1
			import sys
			src, dst, old, new = sys.argv[1:]
			s = open(src).read()
			assert s.count(old) == 1, "the mutant does not apply (" + src + " changed): " + old
			open(dst, "w").write(s.replace(old, new))
		PY
		if [ "$dst" != "$m/$file" ]; then
			local app
			app=$(basename "${file%/app.roc}" .roc)
			rm -f "$m/build/$opt/$app.wasm"
			scripts/roc-build-app.sh "$roc" "$opt" "$dst" "$m/build/$opt/$app.wasm" >"$work/out/served-$name.build" 2>&1 ||
				{ cat "$work/out/served-$name.build" >&2; echo "spec-web: the mutant app ($what) did not build" >&2; exit 1; }
		fi
		port2=$(scripts/free-port.sh 1 $((port + 1)))
		(cd "$m" && exec node "$root/platforms/web/www/serve.mjs" "$port2" "$opt") >"$work/out/served-$name.log" 2>&1 &
		srv=$!
		for _ in $(seq 100); do curl -sf -o /dev/null "http://127.0.0.1:$port2/counter/" && break; sleep 0.1; done
		JOY_E2E_URL="http://127.0.0.1:$port2" timeout 120 "$work/out/web.bin" "$spec" >"$work/out/$name.served" 2>"$work/out/$name.served.err"
		rc=$?
		kill $srv 2>/dev/null
		wait $srv 2>/dev/null
		[ $rc -le 1 ] || { cat "$work/out/$name.served.err" >&2; echo "spec-web: the runner on the mutant server ($what) did not run (exit $rc)" >&2; exit 1; }
		if scripts/spec-verdict.sh web "$spec" "$work/out/$name.served" 2>/dev/null; then
			echo "spec-web: the mutant ($what) was not killed" >&2
			exit 1
		fi
		grep -m1 -E '^(fail|error) ' "$work/out/$name.served" | grep -q "^fail [0-9]* $check " ||
			{ echo "spec-web: the mutant ($what) was not killed at $check: $(grep -m1 -E '^(fail|error) ' "$work/out/$name.served")" >&2; exit 1; }
		echo "spec-web: mutant ($what) killed: $(grep -m1 -E '^fail ' "$work/out/$name.served" | sed 's/ # .*//')"
	}
	clock=platforms/web/www/test-clock.js
	served_mutant 'the test clock without its seek' tests/parity/specs/anim_clock.scm expect-css $clock 'else a.currentTime = t;' ';'
	served_mutant 'the test clock without its frame count' tests/parity/specs/frame_tween.scm expect-frames $clock '      frames++;' ''
	served_mutant 'the test clock without its pending frames' tests/parity/specs/frame_tween.scm expect-animating $clock 'animating: () => raf.size > 0 ||' 'animating: () =>'
	while IFS='|' read -r -u 3 spec old new check what; do
		case $spec in '#'* | '') continue ;; esac
		served_mutant "$what" "$spec" "$check" "$(app_of "$spec")" "$old" "$new"
	done 3<scripts/spec-parity-mutants.txt
fi
echo "spec-web: ok"
