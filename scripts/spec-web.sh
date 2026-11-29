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
# typed check it names. The served-page specs (BOINK_SPECS 6.6, DP0: examples/hydrate/specs)
# run on the same server through `web --base URL`, and three runner mutants of their checks
# (the header value, the server nodes' identity, "lacks") are each killed by a failing spec.
#
# Usage: scripts/spec-web.sh <roc> <opt> <port> [--no-mutant | --mutants | --serve-dir DIR SPEC...].
# Run from the repo root after `zig build host`. --no-mutant runs the specs only (zig build
# spec-web, ci step spec-web); --mutants runs the mutants only, on a runner checked on the
# counter spec first (zig build spec-web-mutants, ci step spec-web-mutants): the two steps each
# stay well under the 600 s cap of a ci job, which the whole script came near (DP0). With
# neither flag, both. --serve-dir DIR runs SPEC... (default: the spec list below) against the
# apps another build put in DIR (build/NAME: build/boink-OPT, build/l3-sets-OPT), served by
# serve.mjs as they are: no app is built here, and no mutant or served-page spec runs; the
# goldens are the same (BOINK_SPECS 6.11). Work files: .tmp/spec-web/ (.tmp/spec-web-mutants/
# with --mutants, .tmp/spec-web-NAME/ with --serve-dir).
# BLESS=1 writes the goldens from the web lines (scripts/spec-verdict.sh), with no mutant.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3 mutant=1 only_mutants=0 serve=""
[ "${4:-}" = --no-mutant ] && mutant=0
[ "${4:-}" = --mutants ] && only_mutants=1
if [ "${4:-}" = --serve-dir ]; then
	serve=${5:-}
	serve=${serve%/}
	case $serve in
		build/?*) ;;
		*) echo "spec-web: --serve-dir takes a build directory build/NAME, got '$serve'" >&2; exit 2 ;;
	esac
	shift 5
	mutant=0
fi
cd "$root" || exit 2
scripts/free-port.sh --check "$port" 1 || exit 1
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
specs=(examples/counter/specs/counter.scm tests/spec/specs/locators.scm tests/spec/specs/steps.scm tests/spec/specs/fields.scm tests/spec/specs/timers.scm examples/fetch/specs/fetch.scm examples/ports/specs/ports.scm examples/todomvc/specs/styled.scm tests/spec/specs/hosts.scm tests/parity/specs/*.scm)
# The specs of a served page (`(setup (page PATH))`, BOINK_SPECS 6.6, DP0): the web runner
# opens `--base URL` + PATH as the server sends it. Here the server is serve.mjs, as an
# external one: the runner gets its URL only through --base, and the app's page holds the
# static render (scripts/prerender.mjs, as zig build web-apps makes it).
served=(examples/hydrate/specs/hydrate.scm examples/hydrate/specs/hydrate_moved.scm examples/hydrate/specs/hydrate_header.scm examples/hydrate/specs/hydrate_lacks.scm)
[ -n "${BLESS:-}" ] && mutant=0 only_mutants=0
work=$root/.tmp/spec-web
[ $only_mutants = 1 ] && work=$root/.tmp/spec-web-mutants
# Another build's apps: serve.mjs serves build/OPT, so OPT is DIR's name under build/.
if [ -n "$serve" ]; then
	[ -d "$serve" ] || { echo "spec-web: no directory $serve (build it first)" >&2; exit 1; }
	[ $# -gt 0 ] && specs=("$@")
	served=()
	opt=${serve#build/}
	work=$root/.tmp/spec-web-${opt//\//-}
fi
rm -rf "$work"
mkdir -p "$work/out"
pw="$root/tools/playwright/node_modules/.bin"
[ -x "$pw/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" JOY_E2E_URL="http://127.0.0.1:$port"

# The app of a spec: its `(setup (app "PATH"))` of the html vocabulary (not a `dvui` one).
app_of() { grep -o '(app "[^"]*"[^)]*)' "$1" | grep -v ' dvui *)$' | sed 's/^(app "\([^"]*\)".*/\1/' | head -1; }

# The apps on the check host, and the dev server.
# A spec the web runner refuses (a NAME.web.verdict) opens no page, so its app is not built.
# With --serve-dir the apps are the other build's, which must have them.
for src in $(for s in "${specs[@]}"; do [ -f "${s%.scm}.web.verdict" ] || app_of "$s"; done | sort -u); do
	app=$(basename "${src%/app.roc}" .roc)
	if [ -n "$serve" ]; then
		[ -f "build/$opt/$app.wasm" ] || { echo "spec-web: $serve has no $app.wasm (for $src)" >&2; exit 1; }
		continue
	fi
	# The check flavor, built here, so the gate needs only the host (zig build host).
	scripts/roc-build-app.sh "$roc" "$opt" "$src" "build/$opt/$app.wasm" || exit 1
done
if [ -z "$serve" ]; then
	scripts/roc-build-app.sh "$roc" "$opt" examples/hydrate/app.roc "build/$opt/hydrate.wasm" || exit 1
	node scripts/prerender.mjs "build/$opt/hydrate.wasm" "build/$opt/hydrate.html" || exit 1
fi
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

# With --mutants, only the counter spec: the runner the served mutants use, and the counter's
# lines for the mutant golden.
if [ $only_mutants = 1 ]; then
	specs=("${specs[0]}")
	served=()
fi
web tests/spec "$work/out/web" "${specs[@]}"
rc=$?
[ $rc -le 1 ] || { cat "$work/out/web.err" "$work/out/web" >&2 2>/dev/null; echo "spec-web: the web runner did not run (exit $rc)" >&2; exit 1; }
bad=0
for s in "${specs[@]}"; do
	name=$(basename "$s" .scm)
	# The web runner prints the specs one after the other; each starts with its `test` line.
	part "$(head_of "$s")" "$work/out/web" >"$work/out/$name.web"
	# A spec that does not parse prints its `error` line with no `test` line (SP4a: a blessed
	# golden came out empty): no lines is a failure here, never a golden.
	if [ ! -s "$work/out/$name.web" ]; then
		echo "spec-web: $s: no lines of its own from the web runner (does it parse? see $work/out/web)" >&2
		bad=1
	elif scripts/spec-verdict.sh web "$s" "$work/out/$name.web"; then
		echo "spec-web: $s ok ($(tail -1 "$work/out/$name.web"))"
	else
		bad=1
	fi
done
# The served specs, on the runner built above, with the base URL as an argument only (the
# environment's points nowhere): each spec's lines against its golden.
[ ${#served[@]} = 0 ] || JOY_E2E_URL=http://127.0.0.1:9 timeout 120 "$work/out/web.bin" --base "$JOY_E2E_URL" "${served[@]}" >"$work/out/served" 2>"$work/out/served.err"
rc=$?
[ $rc -le 1 ] || { cat "$work/out/served.err" "$work/out/served" >&2; echo "spec-web: the web runner did not run the served specs (exit $rc)" >&2; exit 1; }
for s in "${served[@]}"; do
	name=$(basename "$s" .scm)
	part "$(head_of "$s")" "$work/out/served" >"$work/out/$name.web"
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
	# A served spec gets the base URL as an argument (as above).
	local args=("$spec")
	grep -q '(page ' "$spec" && args=(--base "$JOY_E2E_URL" "$spec")
	web "$m/tests/spec" "$work/out/mutant-$key" "${args[@]}"
	[ $? -le 1 ] || { cat "$work/out/mutant-$key.err" >&2; echo "spec-web: the mutant runner ($what) did not run" >&2; exit 1; }
	name=$(basename "$spec" .scm)
	part "$(head_of "$spec")" "$work/out/mutant-$key" >"$work/out/$name.mutant-$key"
	if scripts/spec-verdict.sh web "$spec" "$work/out/$name.mutant-$key" 2>/dev/null; then
		echo "spec-web: the mutant ($what) was not killed" >&2
		exit 1
	fi
	# The mutant's first failing line, or its last line when the spec's own failure became a pass.
	echo "spec-web: mutant ($what) killed: $({ grep -m1 -E '^(fail|error) ' "$work/out/$name.mutant-$key" || tail -1 "$work/out/$name.mutant-$key"; } | sed 's/ # .*//')"
}
if [ $mutant = 1 ]; then
	# No `#app` scope in the locators: the counter's `css "div"` also matches `<div id="app">`.
	mutant 'no #app scope' tests/spec/web.roc 'Css(s) => "#app >> css=${s}"' 'Css(s) => "css=${s}"' "${specs[0]}" scope
	# No test clock: the page URL has no `manual-time`, so serve.mjs does not put
	# test-clock.js in the page, and the `advance` steps of locators.scm fail.
	mutant 'no test clock' tests/spec/web.roc '/?manual-time${bare}${hooks}"' '/?no-clock${bare}${hooks}"' tests/spec/specs/locators.scm clock
	# SP5a (BOINK_SPECS 6.11): the runner that ignores `(bare)` opens todos_flip on the styled
	# TodoMVC page, where an add moves the rows; the runner that always adds `bare` opens the
	# styled-page spec without its style.css, where a todo's edit field shows.
	mutant 'the runner ignores (bare)' tests/spec/web.roc 'bare = if (spec.setup.contains(Bare)) "&bare" else ""' 'bare = ""' tests/parity/specs/todos_flip.scm ignore-bare
	mutant 'the runner always adds bare' tests/spec/web.roc 'bare = if (spec.setup.contains(Bare)) "&bare" else ""' 'bare = "&bare"' examples/todomvc/specs/styled.scm always-bare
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
	# DP0: the served-page checks, each killed by the failing spec kept for it: the header step
	# that ignores the value, the hydration step that reads only app.hydration (not the server
	# nodes), the lacks step that passes whatever the body holds.
	mutant 'the header step ignores the value' tests/spec/web.roc '} else if got == value {' '} else if Bool.True {' examples/hydrate/specs/hydrate_header.scm header
	mutant 'the hydration step ignores node identity' tests/spec/web.roc "if (now.length !== kept.length) return now.length + ' elements under #app, ' + kept.length + ' server nodes'; const k = now.findIndex((n, i) => n !== kept[i]);" 'const k = -1;' examples/hydrate/specs/hydrate_moved.scm identity
	mutant 'the body step ignores lacks' tests/spec/web.roc 'if (body.contains(text)) Err("the body has ${Emit.quote(text)}") else Ok(st)' 'Ok(st)' examples/hydrate/specs/hydrate_lacks.scm lacks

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
	# SP4a: the web host line `resub` (platforms/web/www/test-resub.js) that replays nothing:
	# the scheme subscription sends no second first value, so the log lacks its last entry.
	served_mutant 'the resub hook replays nothing' tests/parity/specs/media_resub.scm expect-text platforms/web/www/test-resub.js 'app.devApply(() => { R.ops = [ptr, w.length]; return true; });' ''
	while IFS='|' read -r -u 3 spec old new check what; do
		case $spec in '#'* | '') continue ;; esac
		served_mutant "$what" "$spec" "$check" "$(app_of "$spec")" "$old" "$new"
	done 3<scripts/spec-parity-mutants.txt
fi
echo "spec-web: ok"
