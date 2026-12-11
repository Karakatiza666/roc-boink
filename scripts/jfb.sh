#!/usr/bin/env bash
# js-framework-benchmark (jfb, krausest/js-framework-benchmark) with the Boink entry
# perf/jfb/boink-keyed (docs/BOINK_BENCHMARKS.md 6). The harness is not in the repo: `fetch`
# puts it at the pinned commit into .tmp/jfb/src.
#
#   scripts/jfb.sh fetch            clone jfb at PIN (sparse: of frameworks/ only vanillajs and
#                                   the entries of OTHERS), then
#                                   `npm ci --ignore-scripts` in server/ and webdriver-ts/ and
#                                   `tsc` in webdriver-ts/. Does nothing when the cache is at PIN
#   scripts/jfb.sh browser          download the Chromium that the harness pins (its Playwright
#                                   version; about 400 MB) into .tmp/jfb/browsers, for `bench`
#   scripts/jfb.sh frameworks [NAME...]   `npm ci --ignore-scripts` and `npm run build-prod` in
#                                   the harness's own entry of each NAME (default: all of
#                                   OTHERS), for `bench`. One NAME to a call keeps each build
#                                   in its own capped job
#   scripts/jfb.sh build            the entry's dist/: examples/jsbench_tpl as release wasm at
#                                   --opt=speed (app.wasm) and the release runtime.js (comments
#                                   stripped). Runs `zig build host boink` first
#   scripts/jfb.sh check            the entry in the harness, headless: jfb's isKeyed (the row
#                                   HTML, and keyed for run, remove and swap), then jfb's smoke
#                                   run (--smoketest: each benchmark of SMOKE once, no result
#                                   files; the memory benchmarks only with a full Chrome).
#                                   Needs fetch and build
#   scripts/jfb.sh ci               `table --check --from` the newest run file of perf/runs,
#                                   then fetch, build, check on the headless shell of
#                                   tools/ms-playwright: the ci step `jfb` (one capped job)
#   scripts/jfb.sh bench [--frameworks LIST] [--allow-dirty] ID...
#                                   the benchmarks whose id contains an ID (01_ to 09_ CPU;
#                                   21_, 22_, 25_ memory; 40_ sizes) for each framework of
#                                   LIST; result files stay in the cache (webdriver-ts/results).
#                                   Refuses a dirty tree without --allow-dirty, and a framework
#                                   that is not built
#   scripts/jfb.sh table [--frameworks LIST] [--readme|--check] [--from FILE]
#                                   the tables of the result files in the cache (median total
#                                   time, memory, sizes) on stdout, and the run file
#                                   perf/runs/<date>-jfb-<commit7>.tsv with the conditions.
#                                   --readme also writes the short table into docs/DEVELOPING.md
#                                   (`jfb-table` marks) and the full table into
#                                   perf/jfb/README.md (`jfb-full-table` marks).
#                                   --check writes nothing into the READMEs: it fails when
#                                   a table there is not the table of the run.
#                                   --from FILE makes the tables from the run file FILE, not
#                                   from the result files: it needs no harness, writes no run
#                                   file, and takes the frameworks from FILE
#
# No subcommand caps itself: run each in a capped job (scripts/job.sh), `bench` one group at
# a time so that each job stays under 600 s. For a run that goes into the READMEs, hold every
# slot, so that no other job of this machine runs beside it:
#   scripts/job.sh --slots heavy=4,medium=2 --timeout 600 -- scripts/jfb.sh bench 01_
#
# Environment: ROC (default tools/roc/roc); JFB_DIR (the cache, default .tmp/jfb/src);
# JFB_CHROME (the browser; default the Chromium of `browser` when it is there, else the
# headless shell of tools/ms-playwright, which scripts/fetch-tools.sh installs);
# JFB_FRAMEWORKS (the default LIST of --frameworks, names of frameworks/keyed/ with spaces or
# commas between them; default: boink, vanillajs and OTHERS);
# JFB_PORT (the harness server's port; default a free one from scripts/free-port.sh, never the
# harness default 8080).
#
# No window, ever: the harness does not get the browser itself but a wrapper that this script
# writes (.tmp/jfb/headless-chrome). The wrapper starts the browser with --headless=new as its
# first argument and without DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS, XAUTHORITY and
# SSH_AUTH_SOCK, whatever the harness passes and whatever the caller's environment holds.
#
# No spare renderer: the wrapper also disables Chrome's feature SpareRendererForSitePerProcess.
# The harness makes the 15 runs of a CPU benchmark in one browser, a new page for each. With a
# spare renderer, the trace of a run can hold the page load and the warmup clicks of that run,
# from before its tracing started; the harness then finds more than one mousedown event and
# stops the benchmark ("at most one mousedown event is expected", 07_create10k each time).
# Chrome uses its last --disable-features argument, so the wrapper takes each one that the
# harness passes (webdriver-ts/src/puppeteerAccess.ts:112 to 126 at the pin: Translate,
# PrivacySandboxSettings4, IPH_SidePanelGenericMenuFeature) and passes one merged argument.
#
# Two limits of the browsers:
#   the headless shell   has no performance.measureUserAgentSpecificMemory, so the memory
#                        benchmarks (21_, 22_, 25_) need a full Chrome (`browser`)
#   a full Chrome        makes a socket under TMPDIR, and a socket path has 107 characters at
#                        most: TMPDIR may have 62 (.tmp/tmp of a checkout whose path has 53)
# The startup group (30_) is not run: its Lighthouse runner takes the fixed port 9999.
# Exit 77: no browser (a skip for ci.sh).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
unset DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS XAUTHORITY SSH_AUTH_SOCK
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
export npm_config_cache=${npm_config_cache:-$ROOT/.tmp/npm-cache}
export NODE_COMPILE_CACHE=${NODE_COMPILE_CACHE:-$ROOT/.tmp/node-compile-cache}
export LANG=en_US.UTF-8
mkdir -p "$TMPDIR"

PIN=0f4e78932bf85ed60b163b801bbdbd720fdda54f
URL=https://github.com/krausest/js-framework-benchmark.git
JFB=${JFB_DIR:-$ROOT/.tmp/jfb/src}
ENTRY=$ROOT/perf/jfb/boink-keyed
NAME=boink # frameworks/keyed/$NAME in the harness
ROC=${ROC:-tools/roc/roc}
case $ROC in /*) ;; *) ROC=$ROOT/$ROC ;; esac
# OTHERS: the harness's own entries (frameworks/keyed/) that a run compares with, beside
# vanillajs, which needs no build.
OTHERS="elm leptos solid react-hooks"
FRAMEWORKS=${JFB_FRAMEWORKS:-$NAME vanillajs $OTHERS}
SMOKE="01_ 02_ 03_ 04_ 05_ 06_ 07_ 08_ 09_ 40_"
MEMORY="21_ 22_ 25_"
BROWSERS=$ROOT/.tmp/jfb/browsers

die() { echo "jfb.sh: $*" >&2; exit 1; }

shell_chrome() { ls "$ROOT"/tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/chrome-headless-shell 2>/dev/null | head -1; }
full_chrome() { ls "$BROWSERS"/chromium-*/chrome-linux64/chrome 2>/dev/null | head -1; }
chrome() {
	local c=${JFB_CHROME:-}
	[ -n "$c" ] || c=$(full_chrome)
	[ -n "$c" ] || c=$(shell_chrome)
	echo "$c"
}
# The headless shell cannot measure memory.
has_memory() { case $BROWSER in */chrome-headless-shell) return 1 ;; *) return 0 ;; esac; }

browser() {
	[ -x "$JFB/webdriver-ts/node_modules/.bin/playwright" ] || die "no harness in $JFB: run scripts/jfb.sh fetch"
	(cd "$JFB/webdriver-ts" && PLAYWRIGHT_BROWSERS_PATH=$BROWSERS node_modules/.bin/playwright install --no-shell chromium) || die "the download of Chromium failed"
	echo "[jfb] browser: $(full_chrome)"
}

fetch() {
	local stamp=$JFB/.boink-fetched want="$PIN $OTHERS" o paths=()
	for o in vanillajs $OTHERS; do paths+=("/frameworks/keyed/$o"); done
	if [ "$(cat "$stamp" 2>/dev/null)" = "$want" ] && [ "$(git -C "$JFB" rev-parse HEAD 2>/dev/null)" = "$PIN" ]; then
		echo "[jfb] harness at ${PIN:0:7} in ${JFB#"$ROOT"/}"
		return 0
	fi
	rm -rf "$JFB"
	mkdir -p "$(dirname "$JFB")"
	git clone --quiet --filter=blob:none --no-checkout --sparse "$URL" "$JFB" || die "the clone of $URL failed"
	git -C "$JFB" sparse-checkout set --no-cone '/*' '!/frameworks/*' "${paths[@]}" || die "sparse-checkout failed"
	git -C "$JFB" checkout --quiet "$PIN" || die "no commit $PIN"
	# --ignore-scripts: no install script runs, so no browser and no chromedriver is downloaded.
	(cd "$JFB/server" && npm ci --ignore-scripts --no-audit --no-fund) || die "npm ci in server/ failed"
	(cd "$JFB/webdriver-ts" && npm ci --ignore-scripts --no-audit --no-fund && node_modules/.bin/tsc) || die "npm ci or tsc in webdriver-ts/ failed"
	echo "$want" > "$stamp"
	echo "[jfb] harness fetched at ${PIN:0:7} into ${JFB#"$ROOT"/}"
}

# The harness's own entries, built as its README says: npm ci, npm run build-prod.
# --ignore-scripts as in fetch. ELM_HOME: the Elm packages go into the cache, not into ~/.elm.
frameworks() {
	local n d t0 tools=$ROOT/.tmp/jfb/tools
	# shellcheck disable=SC2086
	[ $# -gt 0 ] || set -- $OTHERS
	export PATH=$tools/node_modules/.bin:$PATH
	export ELM_HOME=$ROOT/.tmp/jfb/elm-home
	for n; do
		d=$JFB/frameworks/keyed/$n
		[ -f "$d/package-lock.json" ] || die "no entry frameworks/keyed/$n in $JFB (scripts/jfb.sh fetch gets the entries of OTHERS: $OTHERS)"
		t0=$SECONDS
		rm -f "$d/.boink-built"
		# The elm entry's build-prod calls elm-tooling, which is not in its package.json (the
		# harness's own runs have it on PATH): it goes into the cache, at a fixed version.
		if [ "$n" = elm ] && [ ! -x "$tools/node_modules/.bin/elm-tooling" ]; then
			npm install --ignore-scripts --no-audit --no-fund --prefix "$tools" elm-tooling@1.15.1 || die "the install of elm-tooling failed"
		fi
		(cd "$d" && npm ci --ignore-scripts --no-audit --no-fund && npm run build-prod) || die "FAIL the build of frameworks/keyed/$n"
		: > "$d/.boink-built"
		echo "[jfb] frameworks/keyed/$n built: $((SECONDS - t0)) s, $(du -sh "$d" | cut -f1)"
	done
}

build() {
	"$ROOT/tools/zig/zig" build -Droc="$ROC" host boink || die "zig build host boink failed"
	rm -rf "$ENTRY/dist"
	mkdir -p "$ENTRY/dist"
	BOINK=$ROOT/zig-out/bin/boink scripts/roc-build-app.sh "$ROC" speed examples/jsbench_tpl/app.roc "$ENTRY/dist/app.wasm" release || die "the build of examples/jsbench_tpl failed"
	node scripts/strip-js-comments.mjs platforms/web/www/runtime.js "$ENTRY/dist/runtime.js" || die "runtime.js: the comments were not stripped"
	echo "[jfb] entry built: app.wasm $(stat -c %s "$ENTRY/dist/app.wasm") B, runtime.js $(stat -c %s "$ENTRY/dist/runtime.js") B"
}

# The entry as the harness wants it, in frameworks/keyed/$NAME of the cache.
install_entry() {
	local v w dst=$JFB/frameworks/keyed/$NAME
	[ -f "$JFB/webdriver-ts/dist/benchmarkRunner.js" ] || die "no harness in $JFB: run scripts/jfb.sh fetch"
	v=$(sed -n 's/^pub const version = "\(.*\)";/\1/p' zig/boink/src/gen.zig)
	w=$(node -p 'require(process.argv[1])["js-framework-benchmark"].frameworkVersion' "$ENTRY/package.json")
	[ "$v" = "$w" ] || die "perf/jfb/boink-keyed/package.json has frameworkVersion $w, boink is $v (zig/boink/src/gen.zig): set it there and in package-lock.json"
	rm -rf "$dst"
	mkdir -p "$dst"
	cp -r "$ENTRY/package.json" "$ENTRY/package-lock.json" "$ENTRY/index.html" "$ENTRY/dist" "$dst/" || die "the entry is not complete (scripts/jfb.sh build makes dist/)"
	(cd "$dst" && npm run --silent build-prod) || die "build-prod of the entry failed: no dist/app.wasm or dist/runtime.js (scripts/jfb.sh build)"
}

SERVER=""
stop_server() { [ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null; }
# The harness server on a free port of 127.0.0.1; PORT is exported for the runner too.
start_server() {
	local i
	PORT=${JFB_PORT:-$(scripts/free-port.sh 1 auto)} || die "no free port"
	export PORT
	mkdir -p "$ROOT/.tmp/jfb"
	(cd "$JFB/server" && exec node --import tsx index.ts > "$ROOT/.tmp/jfb/server.log" 2>&1) &
	SERVER=$!
	trap stop_server EXIT
	for i in $(seq 100); do
		curl -sf -o /dev/null "http://localhost:$PORT/ls" && break
		sleep 0.1
	done
	curl -sf -o /dev/null "http://localhost:$PORT/ls" || die "the harness server never answered on port $PORT (log .tmp/jfb/server.log)"
	echo "[jfb] harness server on port $PORT"
}

# runner SCRIPT ARG...: a script of webdriver-ts/dist, headless, with the wrapper of need_chrome.
runner() {
	local script=$1
	shift
	(cd "$JFB/webdriver-ts" && node "dist/$script" --headless --chromeBinary "$CHROME" "$@")
}

# BROWSER: the browser binary. CHROME: what the harness starts, the wrapper that makes every
# start headless and drops the names that lead to the caller's desktop, bus, X cookie and agent.
need_chrome() {
	BROWSER=$(chrome)
	if [ -z "$BROWSER" ] || [ ! -x "$BROWSER" ]; then
		echo "[jfb] skip: no browser (scripts/fetch-tools.sh installs the headless shell, or set JFB_CHROME)"
		exit 77
	fi
	CHROME=$ROOT/.tmp/jfb/headless-chrome
	mkdir -p "$ROOT/.tmp/jfb"
	cat > "$CHROME.$$" <<EOF
#!/bin/sh
# Made by scripts/jfb.sh: the browser, always headless, never with the display or bus of the caller,
# and with SpareRendererForSitePerProcess added to the features that the caller disables.
f=SpareRendererForSitePerProcess
n=\$#
while [ "\$n" -gt 0 ]; do
	a=\$1
	shift
	n=\$((n - 1))
	case \$a in
	--disable-features=*) f=\${a#--disable-features=},\$f ;;
	*) set -- "\$@" "\$a" ;;
	esac
done
exec env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS -u XAUTHORITY -u SSH_AUTH_SOCK $(printf '%q' "$BROWSER") --headless=new "\$@" --disable-features="\$f"
EOF
	chmod +x "$CHROME.$$"
	mv "$CHROME.$$" "$CHROME"
	if has_memory && [ ${#TMPDIR} -gt 62 ]; then
		die "TMPDIR ($TMPDIR) has ${#TMPDIR} characters: a full Chrome makes a socket under it, and its path may have 107. Set a TMPDIR of at most 62 characters outside /tmp, or run in a checkout with a shorter path"
	fi
}

check() {
	local out ids=$SMOKE
	need_chrome
	has_memory && ids="$ids $MEMORY"
	install_entry
	start_server
	# isKeyed exits 0 after an exception of its own, so its lines decide.
	out=$(runner isKeyed.js --framework "keyed/$NAME" 2>&1)
	printf '%s\n' "$out"
	if printf '%s\n' "$out" | grep -qE "ERROR|Error in isKeyed|failed" || ! printf '%s\n' "$out" | grep -q "^$NAME-.* It'll appear as keyed in the results"; then
		die "FAIL isKeyed: the entry is not keyed, or its row HTML is not jfb's"
	fi
	echo "[jfb] isKeyed: pass"
	# shellcheck disable=SC2086
	runner benchmarkRunner.js --smoketest --framework "keyed/$NAME" --benchmark $ids || die "FAIL smoke run (benchmarkRunner --smoketest)"
	echo "[jfb] smoke run: pass"
}

# options ARG...: --frameworks LIST and --allow-dirty out of the arguments; the rest is in REST.
# FRAMEWORKS becomes names with spaces between them (commas and a `keyed/` before a name go).
options() {
	DIRTY=0
	REST=()
	while [ $# -gt 0 ]; do
		case $1 in
		--frameworks) [ $# -ge 2 ] || die "--frameworks needs a list"; FRAMEWORKS=$2; shift ;;
		--allow-dirty) DIRTY=1 ;;
		*) REST+=("$1") ;;
		esac
		shift
	done
	FRAMEWORKS=$(printf '%s' "$FRAMEWORKS" | tr ',' ' ' | sed 's|keyed/||g')
	[ -n "${FRAMEWORKS// /}" ] || die "the framework list is empty"
}

bench() {
	local commit f run=()
	options "$@"
	set -- ${REST[@]+"${REST[@]}"}
	[ $# -gt 0 ] || die "bench needs a benchmark id (01_ to 09_, 21_, 22_, 25_, 40_)"
	[ $DIRTY -eq 1 ] || [ -z "$(git status --porcelain)" ] || die "the tree is dirty: commit first, or pass --allow-dirty"
	for f in $FRAMEWORKS; do
		case " $OTHERS " in *" $f "*) [ -f "$JFB/frameworks/keyed/$f/.boink-built" ] || die "frameworks/keyed/$f is not built: run scripts/jfb.sh frameworks $f" ;; esac
		[ "$f" = "$NAME" ] || [ -f "$JFB/frameworks/keyed/$f/package-lock.json" ] || die "no entry frameworks/keyed/$f in $JFB"
		run+=("keyed/$f")
	done
	need_chrome
	if ! has_memory; then
		for id; do
			case " $MEMORY " in *" $id "*) die "bench $id: the headless shell cannot measure memory: run scripts/jfb.sh browser first, or set JFB_CHROME to a full Chrome" ;; esac
		done
	fi
	install_entry
	commit=$(git rev-parse HEAD)
	# The result files of one table are of one commit.
	if [ "$(cat "$JFB/webdriver-ts/results/.boink-commit" 2>/dev/null)" != "$commit" ]; then
		rm -rf "$JFB/webdriver-ts/results"
		mkdir -p "$JFB/webdriver-ts/results"
		echo "$commit" > "$JFB/webdriver-ts/results/.boink-commit"
	fi
	# For the table: the job slots this run holds (scripts/job.sh; 6 with --slots
	# heavy=4,medium=2) and its browser.
	# shellcheck disable=SC2086
	printf '%s\n' ${JOB_SLOT:-} | grep -c . >> "$JFB/webdriver-ts/results/.boink-slots"
	"$BROWSER" --version >> "$JFB/webdriver-ts/results/.boink-browser"
	start_server
	runner benchmarkRunner.js --framework "${run[@]}" --benchmark "$@" || die "FAIL bench $*"
	echo "[jfb] bench $*: done; results in ${JFB#"$ROOT"/}/webdriver-ts/results"
}

table() {
	options "$@"
	# shellcheck disable=SC2086
	node scripts/jfb-table.mjs "$JFB" "$PIN" ${REST[@]+"${REST[@]}"} -- $FRAMEWORKS
}

# The tables of the two READMEs are the tables of the newest run file. Needs no harness and no
# browser, and writes nothing.
tables() {
	local run
	run=$(ls perf/runs/*-jfb-*.tsv 2>/dev/null | tail -1)
	[ -n "$run" ] || { echo "[jfb] tables: no run file in perf/runs"; return 0; }
	table --check --from "$run" > /dev/null || die "FAIL the tables of docs/DEVELOPING.md and perf/jfb/README.md are not the tables of $run"
	echo "[jfb] tables: docs/DEVELOPING.md and perf/jfb/README.md have the tables of $run"
}

cmd=${1:-}
[ $# -gt 0 ] && shift
case $cmd in
fetch) fetch ;;
frameworks) frameworks "$@" ;;
build) build ;;
check) check ;;
browser) browser ;;
ci) tables; JFB_CHROME=$(shell_chrome); need_chrome; fetch; build; check ;;
bench) bench "$@" ;;
table) table "$@" ;;
*) sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
