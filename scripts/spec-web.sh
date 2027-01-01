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
# golden line. The `expect-react` counts (BOINK_SPECS 17) are held to the specs' records
# (DIR/NAME.react) by scripts/react.sh check after the specs (17.5), and have two runner
# mutants, each killed by react.scm's record: every count one more, and the window that starts
# at every step. The typed parity checks (BOINK_SPECS 6.5, SP3e: tests/parity/specs) have their
# own mutants: the Playwright calls of Missing.roc that send nothing (`size` then fails), the
# test clock without its seek, its frame count or its pending frames (served by a second
# server whose platforms/web/www has the mutant test-clock.js), and the app mutants of
# scripts/spec-parity-mutants.txt (the mutant wasm on that second server), each killed at the
# typed check it names. The served-page specs (BOINK_SPECS 6.6, DP0: examples/hydrate_l3/specs)
# run on the same server through `web --base URL`, and three runner mutants of their checks
# (the header value, the server nodes' identity, "lacks") are each killed by a failing spec.
# The store steps (BOINK_SPECS 6.14, SP5j) have six runner mutants and three app mutants, each
# killed by a spec of examples/stopwatch_l3/specs (its app in the site of --build, as every mutant spec's).
# The ports, task failures and timeouts (BOINK_SPECS 6.15, SP5e) have a runner mutant, five
# served mutants of the page scripts (test-ports.js, test-clock.js, runtime.js) and three app
# mutants (examples/ports_l3/app.roc, examples/search_l3/app.roc). The picked files, saves, `pointer-up` and
# the web `drag` (BOINK_SPECS 6.17, SP5f) have a runner mutant each, killed by a spec of
# examples/upload_l3/specs, tests/spec/specs/steps.scm or examples/widgets_l3/specs.
# The debug check's steps (BOINK_SPECS 6.16, SP5g) have two host mutants (runtime.js on the second
# server: the report never read, the law never failing) and a runner mutant (the `expect-react`
# checkpoint that does not read past what they claimed), each killed by a spec of
# examples/promises_l3/specs.
# The runner's waits and its element calls (BOINK_SPECS 6.1, LW1) have two runner mutants: `on!`
# as it was, numbering the elements under #app, killed by tests/spec/specs/marks.scm (the marks
# guard updates the app while the numbers are on), and `expect-law` without the quiet-wait,
# killed by tests/spec/specs/quiet.scm.
# Hydration's repairs, attributes and kept controls (JF3, HY1, RD1b; examples/hydrate_repair_l3/specs,
# served pages whose boot is held, BOINK_SPECS 6.18): a served runtime.js mutant for each rule
# group (M, A, J; one per rule where a spec can tell), a runner mutant for each runner line of the
# hold (`release-boot`, `page-script`, `expect-repairs`, `expect-log`, the open of a held page),
# and the hold put in runtime.js, killed by scripts/hold-check.sh (the release flavor is the same
# bytes without the hold), which the specs' run checks on the tree.
# A page without JSPI (RD1a, BOINK_SPECS 6.20; `?nojspi`, test-nojspi.js): three served runtime.js
# mutants (no refusal, a refusal for every app, no onFatal) and a runner mutant (the open that
# does not stop at onFatal), each killed by a nojspi spec.
#
# Usage: scripts/spec-web.sh <roc> <opt> <port> [--build | --no-mutant | --mutants [K/N] |
#        --serve-dir DIR SPEC... | --apps SPEC...].
# Run from the repo root. --build (zig build spec-web-build, ci step spec-web-build; after
# `zig build host boink`) builds what the runs of the two lists below open, into
# .tmp/spec-web-build/: the app of each spec of the lists and of each mutant's spec (the check
# flavor, in its site's build/OPT), the hydrate app with its static render, and the web runner
# (web.bin); then it writes `stamp`, the roc version, OPT and a hash of the build's inputs (the
# files of the apps, the web host, boink, the runner and this script). The runs of the two
# lists (no flag, --no-mutant, --mutants) build none of it: they serve that site and run that
# runner, and fail at once when the build is missing, did not finish, or its stamp is not that
# of the tree now (stale), so a ci job of the specs only runs specs (SPW1: spec-web, which built
# its apps in its own job, reached the 600 s cap under load before a spec ran). A mutant still
# builds what it changes: its runner, or its app or package (`served_mutant`), in its part.
# --no-mutant runs the specs only (zig build
# spec-web, ci step spec-web); --mutants runs the mutants only, on a runner checked on the
# counter spec first (zig build spec-web-mutants); with K/N only the mutants whose number is K
# modulo N (zig build spec-web-mutants-1 to -7, ci steps of the same names: `1/7` to `7/7`), so
# each step stays well under the 600 s cap of a ci job (all 19 mutants took 421 s after SP5a,
# SP5j and SP5d made them 29, and they grew with each row since; the total today is the last
# line of a run, `spec-web: R of the T mutants run (part K/N)`; BOINK_SPECS 6.12). With no flag,
# the specs and every mutant.
# --serve-dir DIR runs SPEC...
# (default: the spec list below) against the apps another build put in DIR (build/NAME:
# build/boink-OPT, build/l3-sets-OPT), served by serve.mjs as they are: no app is built here,
# and no mutant or served-page spec runs; the goldens are the same (BOINK_SPECS 6.11). --apps
# runs SPEC... (default: every examples/*/specs/*.scm of a serve.mjs page that the two lists
# below do not hold) against the apps of `zig build web-apps` in build/OPT, on the runner of
# --build (zig build spec-web-apps, ci step spec-web-apps; BOINK_SPECS 6.12); no mutant. It
# builds neither: it fails at once when web-apps's stamp (build/OPT/web-apps.stamp) or the
# build's is missing or not the tree's (SPW2).
# Every mode runs its specs at most CHUNK (default 25) to a runner call, each call `timeout
# 300`, and prints its elapsed seconds. The server takes the first free port from <port>
# where its own process listens (a run beside this one may probe the same port). Work files:
# .tmp/spec-web/ (.tmp/spec-web-mutants/ with --mutants, .tmp/spec-web-mutants-KofN/ with
# K/N, so two parts can run at the same time on one build: none writes a file another reads;
# .tmp/spec-web-NAME/ with --serve-dir, which builds its own runner, .tmp/spec-web-apps/ with
# --apps; .tmp/spec-web-build/ with --build, one at a time in a tree).
# BLESS=1 writes the goldens from the web lines (scripts/spec-verdict.sh), with no mutant.
# SPEC_WEB_RUNTIME=stripped serves runtime.js as a release ships it, without its comments, to
# the specs and the mutants (SJ1; the served mutants of runtime.js are stripped after their
# change); the default serves platforms/web/www/runtime.js as it is.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2 port=$3 mutant=1 only_mutants=0 serve="" apps=0 part="" build=0
[ "${4:-}" = --no-mutant ] && mutant=0
# --build goes through the mutants too, for the apps of their specs (prep=collect below).
[ "${4:-}" = --build ] && build=1
if [ "${4:-}" = --mutants ]; then
	only_mutants=1
	part=${5:-}
	if [ -n "$part" ]; then
		[[ $part =~ ^[1-9][0-9]*/[1-9][0-9]*$ ]] && [ "${part%/*}" -le "${part#*/}" ] ||
			{ echo "spec-web: --mutants takes K/N with 1 <= K <= N, got '$part'" >&2; exit 2; }
	fi
fi
if [ "${4:-}" = --apps ]; then
	apps=1
	mutant=0
	shift 4
fi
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
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
# The specs of one runner call at most; each call has `timeout 300`.
chunk=${CHUNK:-25}
[[ $chunk =~ ^[1-9][0-9]*$ ]] || { echo "spec-web: CHUNK takes a number of specs, got '$chunk'" >&2; exit 2; }
# SPEC_WEB_RUNTIME=stripped (SJ1): the pages get runtime.js as a release ships it, without its
# comments (scripts/strip-js-comments.mjs), from the server's tree and from each served
# mutant's, where a mutant of runtime.js is stripped after its change (mutate, then strip; it
# must still change the stripped file). The runs of the two lists only (spec-web, the
# spec-web-mutants parts); --build serves nothing and does not read it.
stripped=0
case ${SPEC_WEB_RUNTIME:-} in
	"") ;;
	stripped) [ $build = 1 ] || stripped=1 ;;
	*) echo "spec-web: SPEC_WEB_RUNTIME takes 'stripped', got '$SPEC_WEB_RUNTIME'" >&2; exit 2 ;;
esac
if [ $stripped = 1 ] && { [ -n "$serve" ] || [ $apps = 1 ]; }; then
	echo "spec-web: SPEC_WEB_RUNTIME=stripped runs the two lists only (no --serve-dir or --apps)" >&2
	exit 2
fi
specs=(examples/counter_l3/specs/counter.scm tests/spec/specs/locators.scm tests/spec/specs/steps.scm tests/spec/specs/fields.scm tests/spec/specs/keys.scm tests/spec/specs/title.scm tests/spec/specs/timers.scm tests/spec/specs/sub_reply.scm tests/spec/specs/react.scm tests/spec/specs/react_tasks.scm tests/spec/specs/react_ix.scm tests/spec/specs/read_sets_items.scm tests/spec/specs/read_sets_nominal.scm tests/spec/specs/read_sets_hidden.scm tests/spec/specs/derived.scm tests/spec/specs/derived_hidden.scm tests/spec/specs/derived_keys.scm tests/spec/specs/snippet_names.scm tests/spec/specs/record_pun.scm tests/spec/specs/await_keys.scm tests/spec/specs/effect_keys.scm tests/spec/specs/effect_do.scm tests/spec/specs/effect_do_quiet.scm tests/spec/specs/effect_comp.scm tests/spec/specs/effect_slot.scm tests/spec/specs/lambda_reads.scm tests/spec/specs/effect_hold.scm tests/spec/specs/await_hold.scm tests/spec/specs/await_delay.scm tests/spec/specs/item_label.scm tests/spec/specs/item_label_other.scm tests/spec/specs/item_label_keys.scm tests/spec/specs/each_reads.scm tests/spec/specs/each_reads_nest.scm tests/spec/specs/each_iter.scm tests/spec/specs/edit_map.scm tests/spec/specs/edit_filter.scm examples/fetch_l3/specs/fetch.scm tests/spec/specs/fetch_stub.scm tests/spec/specs/form_task.scm tests/spec/specs/fetch_directives.scm tests/spec/specs/fetch_stream.scm examples/api_l3/specs/api.scm examples/api_l3/specs/api-web.scm examples/form/specs/form.scm examples/loads/specs/loads.scm examples/ports_l3/specs/ports.scm examples/todomvc_l3/specs/styled.scm tests/spec/specs/hosts.scm tests/spec/specs/urls.scm tests/spec/specs/anim_urls.scm tests/spec/specs/props.scm tests/spec/specs/styles.scm tests/spec/specs/names.scm tests/spec/specs/markup.scm tests/spec/specs/raw_text_web.scm tests/spec/specs/template_reader.scm tests/spec/specs/static_inert.scm tests/spec/specs/clobber.scm tests/spec/specs/gen_names.scm examples/macos/effects/specs/effects.scm tests/spec/specs/hidden_acts.scm tests/spec/specs/match.scm tests/spec/specs/focus.scm tests/spec/specs/slots.scm tests/spec/specs/hidden_tasks.scm tests/spec/specs/top.scm tests/spec/specs/top_at.scm tests/spec/specs/loads.scm tests/spec/specs/loads_show.scm tests/spec/specs/loads_app.scm tests/spec/specs/loads_routes.scm tests/spec/specs/loads_nest.scm tests/spec/specs/loads_save.scm tests/spec/specs/loads_cancel.scm tests/spec/specs/loads_hold.scm tests/spec/specs/task_event.scm tests/spec/specs/loads_nojspi.scm tests/spec/specs/task_trap.scm tests/spec/specs/task_trap_window.scm tests/spec/specs/restart.scm tests/spec/specs/restart_view.scm tests/spec/specs/restart_limit.scm tests/spec/specs/restart_mount.scm tests/spec/specs/restart_late.scm tests/spec/specs/restart_task.scm tests/spec/specs/restart_none.scm tests/spec/specs/nojspi_tasks.scm tests/spec/specs/nojspi_plain.scm tests/spec/specs/marks.scm tests/spec/specs/quiet.scm tests/spec/specs/router.scm tests/spec/specs/router_fragment.scm tests/spec/specs/router_transitions.scm tests/spec/specs/router_restore.scm tests/spec/specs/leave_fragment.scm tests/spec/specs/leave_fragment_twice.scm tests/spec/specs/leave.scm tests/spec/specs/static_nodes.scm tests/spec/specs/typed_multiple.scm tests/spec/specs/persist.scm tests/spec/specs/persist_record.scm tests/spec/specs/persist_old.scm tests/spec/specs/query.scm tests/spec/specs/route_query.scm tests/spec/specs/route_guard.scm tests/spec/specs/stored_msgpack.scm tests/spec/specs/blocked_storage.scm tests/spec/specs/blocked_storage_session.scm tests/spec/specs/blocked_storage_local.scm tests/spec/specs/blocked_storage_full.scm tests/spec/specs/exclusive.scm tests/spec/specs/exclusive_hold.scm tests/spec/specs/exclusive_web.scm tests/spec/specs/worker.scm tests/spec/specs/worker_stop.scm tests/spec/specs/service.scm tests/spec/specs/service_frame.scm tests/spec/specs/service_fork.scm tests/spec/specs/form_hints.scm tests/spec/specs/pointer.scm tests/spec/specs/pointer_values.scm tests/spec/specs/pointer_web.scm tests/spec/specs/lazy_basic.scm tests/spec/specs/lazy_heights.scm tests/spec/specs/lazy_stripe.scm tests/spec/specs/render_value.scm tests/spec/specs/rec_tree.scm tests/spec/specs/rec_forms.scm tests/spec/specs/await_iter.scm tests/spec/specs/rec_outer.scm tests/spec/specs/rec_forms_react.scm tests/spec/specs/rec_tree_react.scm tests/parity/specs/*.scm tests/spec/specs/reducer.scm tests/spec/specs/frame_stats.scm tests/spec/specs/frame_share.scm tests/spec/specs/frame_share_now.scm tests/spec/specs/number_address.scm tests/spec/specs/frame_state.scm tests/spec/specs/service_steady.scm tests/spec/specs/frame_write.scm tests/spec/specs/frame_tell.scm tests/spec/specs/frame_wake.scm tests/spec/specs/frame_write_stale.scm tests/spec/specs/frame_write_silent.scm tests/spec/specs/frame_write_scroll.scm tests/spec/specs/controls.scm tests/spec/specs/when_wake.scm tests/spec/specs/worker_stream.scm tests/spec/specs/tape.scm)
# The specs of a served page (`(setup (page PATH))`, BOINK_SPECS 6.6, DP0): the web runner
# opens `--base URL` + PATH as the server sends it. Here the server is serve.mjs, as an
# external one: the runner gets its URL only through --base, and the app's page holds the
# static render (scripts/prerender.mjs, as zig build web-apps makes it).
served=(examples/hydrate_l3/specs/hydrate.scm examples/hydrate_l3/specs/hydrate_moved.scm examples/hydrate_l3/specs/hydrate_header.scm examples/hydrate_l3/specs/hydrate_lacks.scm examples/hydrate_fields_l3/specs/hydrate_fields.scm examples/hydrate_repair_l3/specs/*.scm examples/hydrate_await_l3/specs/*.scm examples/hydrate_lazy_l3/specs/*.scm examples/hydrate_value/specs/*.scm examples/hydrate_place/specs/*.scm examples/hydrate_deep/specs/*.scm tests/spec/specs/rec_hydrate.scm tests/spec/specs/rec_cap.scm tests/spec/specs/loads_hydrate.scm)
[ -n "${BLESS:-}" ] && [ $build = 0 ] && mutant=0 only_mutants=0
# SPECS="A.scm B.scm": only these specs, with no served-page spec and no mutant (a quick run while
# working on them, as scripts/spec-driver.sh; its --build builds only their apps).
if [ -n "${SPECS:-}" ]; then
	read -r -a specs <<<"$SPECS"
	served=()
	mutant=0 only_mutants=0
fi
work=$root/.tmp/spec-web
# The build of --build. Its site is the tree serve.mjs serves for the runs of the two lists (the
# www files and examples linked, the apps in its build/OPT), and its runner runs their specs.
# Each run has its own work files, so the mutant parts (1/7 to 7/7) can run at the same time on
# one build: none writes a file another reads. --serve-dir and --apps serve this tree and build
# their runner into their work files.
prebuilt=$root/.tmp/spec-web-build
site=$prebuilt/site
runner=$prebuilt/web.bin
[ $build = 1 ] && work=$prebuilt
if [ $only_mutants = 1 ]; then
	work=$root/.tmp/spec-web-mutants${part:+-${part%/*}of${part#*/}}
fi

# The app of a spec: its `(setup (app "PATH"))` of the html vocabulary (not a `dvui` one).
app_of() { grep -o '(app "[^"]*"[^)]*)' "$1" | grep -v ' dvui *)$' | sed 's/^(app "\([^"]*\)".*/\1/' | head -1; }

# The example of a spec in examples/NAME/specs/: NAME.
example_of() { basename "$(dirname "$(dirname "$1")")"; }

# The runner's arguments before the specs (--apps: the base URL of the page specs).
base=()
# --build: the apps it builds (need_app), ` NAME=SOURCE ` each, and their sources and outputs
# in order.
built=" "
build_srcs=()
build_outs=()
# --apps: the example specs of serve.mjs pages that spec-web does not run (SPEC... if given),
# on the apps zig build web-apps put in build/OPT. A spec of examples/NAME is of a serve.mjs
# page when its app is an html one, or its page is `/NAME/...` (serve.mjs serves NAME there,
# with build/OPT/NAME.html as its static render); the deploy examples' pages (`/`, `/items/3`
# of examples/ssr and examples/spa) are scripts/e2e-deploy.sh's. App and page specs run on one
# runner: `--base` is the server's URL, which an app spec opens `/NAME/` on too.
if [ $apps = 1 ]; then
	work=$root/.tmp/spec-web-apps
	site=$root
	if [ $# -gt 0 ]; then
		specs=("$@")
	else
		listed=" ${specs[*]} ${served[*]} "
		specs=()
		for s in examples/*/specs/*.scm; do
			case $listed in *" $s "*) continue ;; esac
			# A spec whose `(hosts ...)` leaves out web is another runner's (the web runner prints no lines for it).
			h=$(grep -o '(hosts [^)]*)' "$s" | head -1)
			case $h in "" | *" web"[\ \)]* | *" web") ;; *) continue ;; esac
			if [ -n "$(app_of "$s")" ] || grep -q "(page \"/$(example_of "$s")/" "$s"; then specs+=("$s"); fi
		done
	fi
	served=()
	if [ ${#specs[@]} = 0 ]; then
		echo "spec-web: --apps: no example spec of a serve.mjs page outside spec-web's lists"
		echo "spec-web: ok ($SECONDS s)"
		exit 0
	fi
	echo "spec-web: --apps: ${#specs[@]} specs"
fi
# Another build's apps: serve.mjs serves build/OPT, so OPT is DIR's name under build/.
if [ -n "$serve" ]; then
	[ -d "$serve" ] || { echo "spec-web: no directory $serve (build it first)" >&2; exit 1; }
	[ $# -gt 0 ] && specs=("$@")
	served=()
	opt=${serve#build/}
	work=$root/.tmp/spec-web-${opt//\//-}
	site=$root runner=$work/out/web.bin
fi
rm -rf "$work"
mkdir -p "$work/out"
if [ $build = 1 ]; then
	mkdir -p "$site/platforms/web/www" "$site/build/$opt"
	ln -s "$root/examples" "$site/examples"
	mkdir -p "$site/tests"
	ln -s "$root/tests/spec" "$site/tests/spec"
	for f in platforms/web/www/*; do ln -s "$root/$f" "$site/$f"; done
else
	pw="$root/tools/playwright/node_modules/.bin"
	[ -x "$pw/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
	export PATH="$pw:$PATH" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright"
fi

# stamp: what the build of --build is made from (scripts/build-stamp.sh: the roc version, OPT and
# one hash of the files of the apps, the web host and boink), with the runner's and the specs'
# files, this script and the parity mutants' list, which say what it builds.
stamp() { scripts/build-stamp.sh "$roc" "$opt" tests/parity tests/spec scripts/spec-web.sh scripts/spec-parity-mutants.txt; }

# check_stamp FILE WHAT NOW HOW: the stamp FILE of the build WHAT is NOW, the stamp of the tree;
# else the run fails here, with HOW to build it. It never builds.
check_stamp() {
	[ -f "$1" ] || { echo "spec-web: no $2, or it did not finish: $4" >&2; exit 1; }
	if [ "$3" != "$(cat "$1")" ]; then
		echo "spec-web: the $2 is stale: the tree changed since it was built ($4)" >&2
		sed 's/^/spec-web:   built from: /' "$1" >&2
		sed 's/^/spec-web:   the tree:   /' <<<"$3" >&2
		exit 1
	fi
}

# need_build: the build of --build is there, finished (its stamp is written last) and made from
# this tree as it is now; else the run fails here. It never builds: a ci job of the specs runs
# specs only (spec-web-build is its own job before them).
need_build() {
	local f
	check_stamp "$prebuilt/stamp" "build in .tmp/spec-web-build" "$(stamp)" "zig build spec-web-build; zig build spec-web, spec-web-mutants-N and spec-web-apps build it first without -Dprebuilt-spec-web"
	for f in web.bin apps "site/build/$opt/hydrate_l3.wasm" "site/build/$opt/hydrate_l3.html" "site/build/$opt/hydrate_fields_l3.wasm" "site/build/$opt/hydrate_fields_l3.html" "site/build/$opt/hydrate_repair_l3.wasm" "site/build/$opt/hydrate_repair_l3.html" "site/build/$opt/hydrate_await_l3.wasm" "site/build/$opt/hydrate_await_l3.html" "site/build/$opt/hydrate_lazy_l3.wasm" "site/build/$opt/hydrate_lazy_l3.html" "site/build/$opt/hydrate_value.wasm" "site/build/$opt/hydrate_value.html" "site/build/$opt/hydrate_place.wasm" "site/build/$opt/hydrate_place.html" "site/build/$opt/hydrate_deep.wasm" "site/build/$opt/hydrate_deep.html" "site/build/$opt/rec_tree.wasm" "site/build/$opt/rec_tree.html" "site/build/$opt/rec_cap.wasm" "site/build/$opt/rec_cap.html" "site/build/$opt/loads_hydrate.wasm" "site/build/$opt/loads_hydrate.html"; do
		[ -s "$prebuilt/$f" ] || { echo "spec-web: the build in .tmp/spec-web-build has no $f: zig build spec-web-build" >&2; exit 1; }
	done
}

# need_app SPEC [other]: the html app of SPEC in the site's build/OPT (app_wasm, app_name).
# --build takes it into its list (it builds the list at its end); a run fails when the build lacks
# it. serve.mjs serves an app at /NAME/, NAME its directory's name (examples/modal_l3/app.roc,
# examples/stopwatch_l3/app.roc), so two apps of one name cannot both be on the site: the first in the
# list is, the next is built beside it (other/SOURCE.wasm), which only `other` takes (a served
# mutant, whose server serves it in its place).
need_app() {
	local src app on
	app_wasm="" app_name=""
	# A spec the web runner refuses opens no page.
	[ -f "${1%.scm}.web.verdict" ] && return 0
	src=$(app_of "$1")
	[ -n "$src" ] || return 0
	app=$(basename "${src%/app.roc}" .roc)
	if [ $build = 1 ]; then
		case $built in *" $app=$src "*) return 0 ;; esac
		case $built in
			*" $app="*) build_outs+=("$prebuilt/other/$src.wasm") ;;
			*) build_outs+=("$site/build/$opt/$app.wasm") ;;
		esac
		built+=" $app=$src "
		build_srcs+=("$src")
		return 0
	fi
	app_name=$app app_wasm=$site/build/$opt/$app.wasm
	grep -qxF "$app $src" "$prebuilt/apps" && [ -f "$app_wasm" ] && return 0
	app_wasm=$prebuilt/other/$src.wasm
	[ "${2:-}" = other ] && [ -f "$app_wasm" ] && return 0
	on=$(grep "^$app " "$prebuilt/apps" | cut -d' ' -f2-)
	if [ -n "$on" ] && [ "$on" != "$src" ]; then
		echo "spec-web: $1 opens $src, but the site's $app.wasm is $on's: serve.mjs serves both at /$app/, so only a served mutant can serve it" >&2
	else
		echo "spec-web: the build in .tmp/spec-web-build has no $app.wasm (the app of $1): zig build spec-web-build" >&2
	fi
	return 1
}

# The apps on the check host. A spec the web runner refuses (a NAME.web.verdict) opens no page,
# so it needs no app. With --serve-dir the apps are the other build's, which must have them; with
# --apps they are zig build web-apps's in build/OPT, a page spec's too (build/OPT/NAME.wasm). The
# runs of the two lists take them from the build of --build.
# --apps builds nothing either (SPW2): the apps are zig build web-apps's, whose stamp
# (build/OPT/web-apps.stamp, scripts/build-stamp.sh, written last) must be the tree's, and the
# runner is the one of --build.
if [ $apps = 1 ]; then
	check_stamp "build/$opt/web-apps.stamp" "web-apps build in build/$opt" "$(scripts/build-stamp.sh "$roc" "$opt"; echo "flavor check")" "zig build web-apps, ci step apps; zig build spec-web-apps builds it first without -Dprebuilt-apps"
	need_build
	for s in "${specs[@]}"; do
		[ -f "${s%.scm}.web.verdict" ] || [ -n "$(app_of "$s")" ] || [ -f "build/$opt/$(example_of "$s").wasm" ] ||
			{ echo "spec-web: build/$opt has no $(example_of "$s").wasm (for $s; zig build web-apps makes it)" >&2; exit 1; }
	done
fi
if [ -n "$serve" ] || [ $apps = 1 ]; then
	for src in $(for s in "${specs[@]}"; do [ -f "${s%.scm}.web.verdict" ] || app_of "$s"; done | sort -u); do
		app=$(basename "${src%/app.roc}" .roc)
		# BOINK_PAGE_AS (NAME=SERVED ...): the build serves the app of a spec under another name.
		for kv in ${BOINK_PAGE_AS:-}; do [ "${kv%%=*}" = "$app" ] && app=${kv#*=}; done
		[ -f "build/$opt/$app.wasm" ] && continue
		if [ -n "$serve" ]; then
			echo "spec-web: $serve has no $app.wasm (for $src)" >&2
		else
			echo "spec-web: build/$opt has no $app.wasm (for $src; zig build web-apps makes it)" >&2
		fi
		exit 1
	done
else
	# --build: the stamp of the tree before it builds (a file changed during the build makes the
	# build stale).
	if [ $build = 1 ]; then built_from=$(stamp); else need_build; fi
	# With --mutants only the counter's app here: each mutant's when its part runs it.
	upfront=("${specs[@]}")
	[ $only_mutants = 1 ] && upfront=("${specs[0]}")
	for s in "${upfront[@]}"; do need_app "$s" || exit 1; done
fi

# serve_on DIR FROM LOG: serve.mjs in DIR on the first free port from FROM (free-port.sh), kept
# only once its own process listens there: the probe is racy (CI3), and a run beside this one
# (the other mutant part) may take the same port, so a page that answers may be the other
# server's. Else the next port. Sets srv (its pid) and srv_port.
serve_on() {
	local dir=$1 p=$2 log=$3 try
	for try in $(seq 20); do
		p=$(scripts/free-port.sh 1 "$p") || return 1
		(cd "$dir" && exec node "$root/platforms/web/www/serve.mjs" "$p" "$opt") >"$log" 2>&1 &
		srv=$! srv_port=$p
		for _ in $(seq 100); do
			kill -0 $srv 2>/dev/null || break
			if curl -sf -o /dev/null "http://127.0.0.1:$p/counter_l3/" && ss -ltnpH "sport = :$p" | grep -q "pid=$srv,"; then return 0; fi
			sleep 0.1
		done
		kill $srv 2>/dev/null
		wait $srv 2>/dev/null
		p=$((p + 1))
	done
	return 1
}

# Build a web runner from tests/spec/ (or a copy of it at the same depth) into OUT.bin.
web_build() {
	local dir=$1 out=$2
	rm -f "$out.bin"
	# roc exits 2 on a warning (roc-playwright 0.15.1 has one), so the binary decides.
	"$roc" build $ROC_LOWER --output="$out.bin" "$dir/web.roc" >"$out.build" 2>&1
	[ -x "$out.bin" ] || { cat "$out.build" >&2; return 2; }
}

# The lines of one spec in a runner's output: from its `test` line to its last line.
part() { awk -v h="$1" '$0 == h { on = 1 } on { print } on && /^(passed |failed at step |error )/ { exit }' "$2"; }

# The `test` line of a spec: `test "NAME"` from its `(test "NAME"` (a name with no escapes).
head_of() { grep -m1 -o '(test "[^"]*"' "$1" | sed 's/^(//'; }

# The runs: the dev server on the site, then the specs. --build runs nothing.
if [ $build = 0 ]; then
	command -v ss >/dev/null || { echo "spec-web: no ss (iproute2), which tells whose server holds a port" >&2; exit 1; }
	serve_site=$site
	if [ $stripped = 1 ]; then
		# The site with the stripped runtime.js: its own tree in this run's work files.
		rt_stripped=$work/runtime.js
		node scripts/strip-js-comments.mjs platforms/web/www/runtime.js "$rt_stripped" || { echo "spec-web: the comments of runtime.js were not stripped" >&2; exit 1; }
		serve_site=$work/site
		mkdir -p "$serve_site/platforms/web/www"
		ln -s "$site/examples" "$serve_site/examples"
		ln -s "$site/build" "$serve_site/build"
		for f in "$site"/platforms/web/www/*; do ln -s "$f" "$serve_site/platforms/web/www/${f##*/}"; done
		ln -sfn "$rt_stripped" "$serve_site/platforms/web/www/runtime.js"
		echo "spec-web: SPEC_WEB_RUNTIME=stripped: runtime.js without its comments, $(wc -c <"$rt_stripped") B (the source: $(wc -c <platforms/web/www/runtime.js) B)"
	fi
	serve_on "$serve_site" "$port" "$work/out/serve.log" || { echo "spec-web: the dev server did not start on a port from $port" >&2; exit 1; }
	server=$srv
	trap 'kill $server 2>/dev/null || true' EXIT
	export JOY_E2E_URL=http://127.0.0.1:$srv_port
	# The DevTools port of the runner's Chromium, for the `ime` step (tests/spec/cdp.mjs; JF1).
	SPEC_CDP_PORT=$(scripts/free-port.sh 1 $((srv_port + 100))) || { echo "spec-web: no free port for DevTools from $((srv_port + 100))" >&2; exit 1; }
	export SPEC_CDP_PORT
	[ $apps = 0 ] || base=(--base "$JOY_E2E_URL")

	# With --mutants, only the counter spec: the runner the served mutants use, and the counter's
	# lines for the mutant golden.
	if [ $only_mutants = 1 ]; then
		specs=("${specs[0]}")
		served=()
	fi
	# The specs on one runner, CHUNK at most to a call (each `timeout 300`), the lines of the calls
	# one after the other in out/web.
	# --serve-dir: its own runner (the other runs take the build's).
	[ "$runner" = "$prebuilt/web.bin" ] || web_build tests/spec "$work/out/web" || { echo "spec-web: the web runner did not build" >&2; exit 1; }
	: >"$work/out/web"
	: >"$work/out/web.err"
	for ((i = 0; i < ${#specs[@]}; i += chunk)); do
		timeout 300 "$runner" "${base[@]}" "${specs[@]:i:chunk}" >>"$work/out/web" 2>>"$work/out/web.err"
		rc=$?
		[ $rc -le 1 ] || { cat "$work/out/web.err" "$work/out/web" >&2 2>/dev/null; echo "spec-web: the web runner did not run specs $((i + 1)) to $((i + chunk)) (exit $rc)" >&2; exit 1; }
	done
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
	# The served specs, on the same runner, with the base URL as an argument only (the
	# environment's points nowhere): each spec's lines against its golden.
	[ ${#served[@]} = 0 ] || JOY_E2E_URL=http://127.0.0.1:9 timeout 300 "$runner" --base "$JOY_E2E_URL" "${served[@]}" >"$work/out/served" 2>"$work/out/served.err"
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
	# The boot hold is test-only (BOINK_SPECS 6.18): the release flavor's files are the same bytes
	# without it (scripts/hold-check.sh).
	if [ -z "$serve" ] && [ $apps = 0 ] && [ $only_mutants = 0 ] && ! scripts/hold-check.sh; then
		echo "spec-web: the release flavor has the boot hold in it (scripts/hold-check.sh)" >&2
		bad=1
	fi
	# The counts of the checkpoints (BOINK_SPECS 17.5): the react lines of the specs this run ran
	# against their records. Not with --serve-dir, whose apps are another build's (the records hold
	# the check host's counts), nor with --mutants (it runs only the counter spec).
	if [ -z "$serve" ] && [ $only_mutants = 0 ] && ! scripts/react.sh check --runner web --out "$work" "${specs[@]}" "${served[@]}"; then
		echo "spec-web: the counts differ from the records (scripts/react.sh check)" >&2
		bad=1
	fi
	# Exit 1 is a failed or refused spec, which its golden may expect.
	[ $bad = 0 ] || { echo "spec-web: FAIL ($SECONDS s)" >&2; exit 1; }
fi

# --mutants K/N: the mutants below are numbered from 1 in their order, and this run takes those
# whose number is K modulo N (all of them without K/N). pick: the next number, and whether this
# run takes it.
taken=0 ran=0
pick() {
	taken=$((taken + 1))
	[ -z "$part" ] || [ $(((taken - 1) % ${part#*/})) = $((${part%/*} - 1)) ] || return 1
	ran=$((ran + 1))
}

# The mutants: a copy of the web runner (tests/spec/ and packages/spec/) with one change must
# fail the compare of one spec. mutant NAME FILE OLD NEW SPEC KEY: NAME for the messages, OLD to
# NEW in FILE (once; tests/spec/web.roc or packages/spec/Step.roc), KEY names the work files.
# The runner mutants run in two passes (runner_mutants below): with prep=1 each mutant's copy
# is made and its runner built in the background, BUILDS (default 3) at a time, as a runner
# build (about 30 s, one roc build) is most of a mutant's time; with prep=0 each runs its spec.
# With prep=collect (--build) a mutant and a served mutant only take their spec's app into the
# build's list: what a mutant changes (its runner, its app, its package) is built in the part
# that runs it.
builds=${BUILDS:-3}
[[ $builds =~ ^[1-9][0-9]*$ ]] || { echo "spec-web: BUILDS takes a number of builds, got '$builds'" >&2; exit 2; }
# Each mutant's run (its runner, its browser) has a memory cap of its own (scripts/mutant-cap.sh),
# so a mutant that loops and grows memory is ended by it, not by the cap of the ci job's slot,
# and counts as killed. A mutant run peaks at 197 to 299 MiB (MUT1, 2026-12-10); the runaway
# one (the end of the input does not end a comment) reached 12.9 GiB in a heavy slot.
mutant_mem=${MUTANT_MEM:-1.5G}
prep=0
builders=()
mutant() {
	local what=$1 file=$2 old=$3 new=$4 spec=$5 key=$6 name m=$work/mutant-$6 out=$work/out/mutant-$6
	[ $prep != collect ] || { need_app "$spec"; return; }
	pick || return 0
	if [ $prep = 0 ]; then
		run_mutant "$what" "$spec" "$key"
		return
	fi
	mkdir -p "$m/tests/spec" "$m/packages"
	for d in packages/*/; do ln -s "$root/$d" "$m/packages/$(basename "$d")"; done
	rm "$m/packages/spec"
	cp -r packages/spec "$m/packages/spec"
	cp tests/spec/web.roc tests/spec/Missing.roc tests/spec/quiet.js "$m/tests/spec/"
	python3 -I - "$m/$file" "$old" "$new" <<-'PY' || exit 1
		import sys
		p, old, new = sys.argv[1:]
		s = open(p).read()
		assert s.count(old) == 1, "the mutant does not apply (" + p + " changed): " + old
		open(p, "w").write(s.replace(old, new))
	PY
	local live=() b
	for b in "${builders[@]}"; do kill -0 "$b" 2>/dev/null && live+=("$b"); done
	builders=("${live[@]}")
	while [ ${#builders[@]} -ge "$builds" ]; do
		wait -n "${builders[@]}"
		live=()
		for b in "${builders[@]}"; do kill -0 "$b" 2>/dev/null && live+=("$b"); done
		builders=("${live[@]}")
	done
	web_build "$m/tests/spec" "$out" 2>/dev/null &
	builders+=($!)
}
# run_mutant WHAT SPEC KEY: the runner built for KEY runs SPEC (a time limit; a step waits at
# most 5 s for an element) and must fail its golden.
run_mutant() {
	local what=$1 spec=$2 key=$3 name rc out=$work/out/mutant-$3
	need_app "$spec" || exit 1
	[ -x "$out.bin" ] || { cat "$out.build" >&2; echo "spec-web: the mutant runner ($what) did not build" >&2; exit 1; }
	# A served spec gets the base URL as an argument (as above).
	local args=("$spec")
	grep -q '(page ' "$spec" && args=(--base "$JOY_E2E_URL" "$spec")
	scripts/mutant-cap.sh "$mutant_mem" -- timeout 300 "$out.bin" "${args[@]}" >"$out" 2>"$out.err"
	rc=$?
	if [ $rc = 99 ]; then
		echo "spec-web: mutant ($what) killed by its memory cap ($mutant_mem)"
		return
	fi
	[ $rc -le 1 ] || { cat "$out.err" >&2; echo "spec-web: the mutant runner ($what) did not run (exit $rc)" >&2; exit 1; }
	name=$(basename "$spec" .scm)
	part "$(head_of "$spec")" "$work/out/mutant-$key" >"$work/out/$name.mutant-$key"
	# Equal verdict lines: the counts against the record (scripts/react.sh check, BOINK_SPECS
	# 17.5) must differ. Else the mutant's first failing line, or its last line when the spec's
	# own failure became a pass.
	if scripts/spec-verdict.sh web "$spec" "$work/out/$name.mutant-$key" 2>"$out.verdict"; then
		if scripts/react.sh check --runner web --output "$work/out/$name.mutant-$key" "$spec" >"$out.react" 2>&1; then
			echo "spec-web: the mutant ($what) was not killed" >&2
			exit 1
		fi
		echo "spec-web: mutant ($what) killed: by scripts/react.sh check: $(grep -m1 '^react ' "$out.react" | tr -s ' ')"
		return
	fi
	echo "spec-web: mutant ($what) killed: $({ grep -m1 -E '^(fail|error) ' "$work/out/$name.mutant-$key" || tail -1 "$work/out/$name.mutant-$key"; } | sed 's/ # .*//')"
}
if [ $mutant = 1 ]; then
	# LW1: Missing.on! now (one protocol call, nothing written into the page), and as it was.
	on_now=$(cat <<'EOF'
	on! = |page, selector, script| {
		page.find(selector).wait_for!(Attached).map_err(Str.inspect)?
		sel = json(selector)
		run = "(els) => { if (els.length !== 1) return 'E' + els.length + ' elements match ' + ${sel} + ' (one did when the wait ended)'; try { return 'V' + String((${script})(els[0])) } catch (e) { return 'E' + (e instanceof Error ? e.message : String(e)) } }"
		got = Missing.request!(page, page.frame_guid, "evalOnSelectorAll", "{\"selector\":${sel},\"expression\":${json(run)},\"isFunction\":true,\"arg\":{\"value\":{\"v\":\"undefined\"},\"handles\":[]}}")?
		if got.starts_with("V") {
			Ok(got.drop_prefix("V"))
		} else if got.starts_with("E") {
			Err(got.drop_prefix("E"))
		} else {
			Err("the Playwright call evalOnSelectorAll (the protocol of Playwright 1.64) gave no string")
		}
	}
EOF
)
	on_was=$(cat <<'EOF'
	on! = |page, selector, script| {
		_ = page.evaluate!("(() => { window.__specAll = [...document.querySelectorAll('#app *')]; window.__specAll.forEach((e, i) => e.setAttribute('data-spec-at', String(i))); return '' })()")
		at = page.find(selector).attribute!("data-spec-at")
		untag = "window.__specAll.forEach((e) => e.removeAttribute('data-spec-at'))"
		match at {
			Ok(i) => page.evaluate!("(() => { const el = window.__specAll[${i}]; ${untag}; window.__specAll = null; return String((${script})(el)) })()").map_err(Str.inspect)
			Err(e) => {
				_ = page.evaluate!("(() => { ${untag}; window.__specAll = null; return '' })()")
				Err(Str.inspect(e))
			}
		}
	}
EOF
)
	runner_mutants() {
		# No `#app` scope in the locators: the counter's `css "div"` also matches `<div id="app">`.
		mutant 'no #app scope' tests/spec/web.roc 'Css(s) => "#app >> css=${s}"' 'Css(s) => "css=${s}"' "${specs[0]}" scope
		# No test clock: the page URL has no `manual-time`, so serve.mjs does not put
		# test-clock.js in the page, and the `advance` steps of locators.scm fail.
		mutant 'no test clock' tests/spec/web.roc '?manual-time${bare}${hooks}"' '?no-clock${bare}${hooks}"' tests/spec/specs/locators.scm clock
		# SP5a (BOINK_SPECS 6.11): the runner that ignores `(bare)` opens todos_flip on the styled
		# TodoMVC page, where an add moves the rows; the runner that always adds `bare` opens the
		# styled-page spec without its style.css, where a todo's edit field shows.
		mutant 'the runner ignores (bare)' tests/spec/web.roc 'bare = if (spec.setup.contains(Bare)) "&bare" else ""' 'bare = ""' tests/parity/specs/todos_flip.scm ignore-bare
		mutant 'the runner always adds bare' tests/spec/web.roc 'bare = if (spec.setup.contains(Bare)) "&bare" else ""' 'bare = "&bare"' examples/todomvc_l3/specs/styled.scm always-bare
		# SP5: `expect-request` that always expects one request: the steps of fetch_stub.scm with a
		# `:count` of 0 or 2 then fail.
		mutant 'expect-request ignores :count' tests/spec/web.roc ', ${text}, ${count.to_str()})")' ', ${text}, 1)")' tests/spec/specs/fetch_stub.scm request-count
		# SP3e: the Playwright calls that roc-playwright has no function for, and whose answers
		# nobody reads (`call!`), send nothing, so the viewport stays and the `size` step's wait
		# fails.
		mutant 'the Playwright calls of Missing.roc send nothing' tests/spec/Missing.roc 'call! = |page, method, params| Missing.send!(page, call_id, page.page_guid, method, params)' 'call! = |_page, _method, _params| Ok({})' tests/parity/specs/frame_tween.scm calls
		# LW1: `on!` as it was, numbering every element under #app (`data-spec-at`) for a second
		# round trip: the marks guard (web.roc `marks_js`) clicks "+" while the numbers are on,
		# as an app update between two round trips, and marks.scm's `expect-law` fails.
		mutant 'on! numbers the elements' tests/spec/Missing.roc "$on_now" "$on_was" tests/spec/specs/marks.scm on-numbers
		# LW1: `expect-law` without the quiet-wait reads the law while #slow's request is out:
		# quiet.scm's next step sees its task still running.
		mutant 'expect-law does not wait for quiet' tests/spec/web.roc $'ExpectLaw => {\n\t\t\tquiet!(page)?\n' $'ExpectLaw => {\n' tests/spec/specs/quiet.scm law-no-quiet
		# JF1: the field lines of the web runner.
		mutant 'type without its click' tests/spec/web.roc 'document.activeElement === el")? != "true" {' 'document.activeElement === el")? == "never" {' tests/parity/specs/edits_c7_caret_transformed_inside_a_character.scm type-no-click
		mutant 'clipboard writes another text' tests/spec/web.roc 'navigator.clipboard.writeText(${js_str(text)})' "navigator.clipboard.writeText('z' + \${js_str(text)})" tests/parity/specs/edits_c6_caret_transformed_shorter.scm clipboard-other
		mutant 'expect selection in UTF-16 units' tests/spec/web.roc 'const n = (i) => [...el.value.slice(0, i)].length;' 'const n = (i) => i;' tests/parity/specs/edits_c7_caret_transformed_inside_a_character.scm selection-utf16
		mutant 'ime commit sent as a preedit' tests/spec/web.roc 'Commit(text) => ["commit", text]' 'Commit(text) => ["preedit", text, "end"]' tests/parity/specs/edits_i1_refused_commit.scm ime-commit-preedit
		# DP0: the served-page checks, each killed by the failing spec kept for it: the header step
		# that ignores the value, the hydration step that reads only app.hydration (not the server
		# nodes), the lacks step that passes whatever the body holds.
		mutant 'the header step ignores the value' tests/spec/web.roc '} else if got == value {' '} else if Bool.True {' examples/hydrate_l3/specs/hydrate_header.scm header
		mutant 'the hydration step ignores node identity' tests/spec/web.roc "if (now.length !== kept.length) return now.length + ' elements under #app, ' + kept.length + ' server nodes'; const k = now.findIndex((n, i) => n !== kept[i]);" 'const k = -1;' examples/hydrate_l3/specs/hydrate_moved.scm identity
		mutant 'the body step ignores lacks' tests/spec/web.roc 'if (body.contains(text)) Err("the body has ${Emit.quote(text)}") else Ok(st)' 'Ok(st)' examples/hydrate_l3/specs/hydrate_lacks.scm lacks
		# JF3 (BOINK_SPECS 6.18): the runner lines of the boot hold, on examples/hydrate_repair_l3/specs:
		# `release-boot` that does not release (the page has no app), `page-script` that runs
		# nothing (the foreign elements stay), `expect-repairs` and `expect-log` that pass whatever
		# the page printed (each failing spec kept for its golden then passes), and the open that
		# waits for the mount of a held page (it never comes).
		hr=examples/hydrate_repair_l3/specs
		mutant 'release-boot releases nothing' tests/spec/web.roc '"window.testHold ? testHold.release() :' '"window.testHold ? '"'"'ok'"'"' :' $hr/hydr_clean.scm release-none
		mutant 'page-script runs nothing' tests/spec/web.roc "(window.pageScripts)'; f(); return 'ok'" "(window.pageScripts)'; return 'ok'" $hr/hydr_foreign_element.scm page-script-none
		mutant 'expect-repairs ignores the count' tests/spec/web.roc 'if (got == n) Ok(st) else if (got == "none")' 'if (Bool.True) Ok(st) else if (got == "none")' $hr/hydr_check_repairs.scm repairs-any
		mutant 'expect-log ignores the text' tests/spec/web.roc 'testHold.lines.includes(${js_str(text)})' 'true' $hr/hydr_check_log.scm log-any
		mutant 'the open waits for the mount of a held page' tests/spec/web.roc '(window.app?.stats || window.testHold?.held || window.testFatals?.length)' '(window.app?.stats || window.testFatals?.length)' $hr/hydr_clean.scm open-held
		# RD1a: the open that does not stop at a page whose mount ended in onFatal (a refused app).
		mutant 'the open waits for the mount of a refused page' tests/spec/web.roc '(window.app?.stats || window.testHold?.held || window.testFatals?.length)' '(window.app?.stats || window.testHold?.held)' tests/spec/specs/nojspi_tasks.scm open-fatal
		# SP5j (BOINK_SPECS 6.14), on examples/stopwatch_l3/specs: the init script that seeds nothing
		# (reload's first lap is missing), the reload that does not load the page again (the watch
		# still ticks), the init script that seeds again at the reload (the app's new lap is gone),
		# the storage steps without the app's key prefix (no "laps"), expect-no-storage inverted
		# (initial fails), and the key prefix of another wasm name in both seed! and stored_value!
		# (the two agree, but the app does not show the seeded lap: reload fails at step 1).
		sw=examples/stopwatch_l3/specs
		mutant 'the store is not seeded' tests/spec/web.roc '${Str.join_with(sets, "")}' '' $sw/reload.scm not-seeded
		mutant 'reload keeps the page' tests/spec/web.roc 'open!(page, st.url, location)?' '_ = location' $sw/reload.scm reload-keeps-page
		mutant 'reload seeds again' tests/spec/web.roc " || sessionStorage.getItem('spec-store') === '\${n}'" '' $sw/reload.scm reload-reseeds
		mutant 'the storage steps without the key prefix' tests/spec/web.roc 'localStorage.getItem(${prefix_js(st.served_at, js_str(st.url))} + ' 'localStorage.getItem(' $sw/start-stop-reset.scm storage-no-prefix
		mutant 'expect-no-storage inverted' tests/spec/web.roc $'Ok(got) => Err("${Emit.quote(key)} is ${Emit.quote(got)}")\n\t\t\t\tErr(Missing) => Ok(st)' $'Ok(_) => Ok(st)\n\t\t\t\tErr(Missing) => Err("inverted")' $sw/initial.scm no-storage-inverted
		mutant 'the key prefix of another wasm' tests/spec/web.roc "(new URL('app.wasm', \${url})" "(new URL('app2.wasm', \${url})" $sw/reload.scm storage-prefix
		# SP5d: a `check` that sets `checked` and sends `change` with no click: the checkbox of
		# fields.scm counts no click.
		mutant 'check without a click' tests/spec/Missing.roc 'if (el.checked !== ${w}) el.click();' "if (el.checked !== \${w}) { el.checked = \${w}; el.dispatchEvent(new Event('change', { bubbles: true })); }" tests/spec/specs/fields.scm check-no-click
		# SP5e (BOINK_SPECS 6.15): the host line `expect running N` that reads no running tasks.
		mutant 'expect running reads no tasks' tests/spec/web.roc 'stat!(page, st, "app.tasks()", U64.from_str(n) ?? 0)' 'stat!(page, st, "0", U64.from_str(n) ?? 0)' examples/await_l3/specs/await.scm running-not-read
		# SP5f (BOINK_SPECS 6.17): `files` that sets no file (upload picks nothing), `drop` whose
		# DataTransfer holds no file (the input takes none), `expect-saved` that reads no bytes of
		# the save, `pointer-up` that sends nothing (steps.scm's pad counts no up), `drag` that does
		# not move (the slider stays at the press).
		mutant 'files sets no file' tests/spec/web.roc 'Buffers(payloads)' 'Buffers([])' examples/upload_l3/specs/upload.scm files-none
		mutant 'drop with no files' tests/spec/Missing.roc 'for (const [n, t, x] of ${files}) dt.items.add(new File([x], n, { type: t }));' '' examples/upload_l3/specs/upload.scm drop-none
		mutant 'expect-saved reads no bytes' tests/spec/Missing.roc 'new Uint8Array(await hit[1].arrayBuffer())' 'new Uint8Array(0)' examples/upload_l3/specs/upload.scm saved-unread
		mutant 'pointer-up sends nothing' tests/spec/web.roc 'PointerUp(loc, _) => mouse!(page, st, loc, "mouseReleased")' 'PointerUp(_, _) => Ok(st)' tests/spec/specs/steps.scm pointer-up-none
		mutant 'drag does not move' tests/spec/Missing.roc 'mouse_move_with_steps!(page, x2, y2, 4)' 'mouse_move_with_steps!(page, x1, y1, 4)' examples/widgets_l3/specs/widgets.scm drag-still
		# RT1b (BOINK_SPECS 17): every delta count of a window one more (`React.window`), and the
		# window that starts at every step, checks included (the check between "+" and its
		# checkpoint then gives 0 calls): react.scm's record (react.react, scripts/react.sh check)
		# kills both.
		mutant 'the counts one more' packages/spec/React.roc 'kinds = now.kinds.map(|(k, v)| if (gauge(k)) (k, v) else (k, v.minus_saturated(before(k))))' 'kinds = now.kinds.map(|(k, v)| if (gauge(k)) (k, v) else (k, (v + 1).minus_saturated(before(k))))' tests/spec/specs/react.scm counts-one-more
		mutant 'the window starts at every step' tests/spec/web.roc 'if $failed == 0 and checkpoints and Step.is_action(p.step) {' 'if $failed == 0 and checkpoints {' tests/spec/specs/react.scm window-every-step
		# SP5g (BOINK_SPECS 6.16): the checkpoint that does not read past the lines and the law
		# that `expect-promise` and `expect-law-fail` claimed: keys.scm's `expect-react` fails on
		# the claimed each-keys line.
		mutant 'the checkpoint reads the claimed lines' tests/spec/web.roc 'const c = window.__specClaim ?? { promises: 0, law: false }; return (' 'const c = { promises: 0, law: false }; return (' examples/promises_l3/specs/keys.scm react-claims
	}
	if [ $build = 1 ]; then
		prep=collect
		runner_mutants
	else
		# The runners of this run's runner mutants, built at the same time, then each mutant's run.
		prep=1
		runner_mutants
		[ ${#builders[@]} = 0 ] || wait "${builders[@]}"
		prep=0 taken=0 ran=0
		runner_mutants
	fi
	# The runner mutants come first, then the mutants that build no runner, so the parts (every
	# Nth mutant) get the runner builds alike.
	# A changed golden line: the counter's web lines against its golden with line 2 changed.
	if [ $build = 0 ] && pick; then
		sed '2s/$/ (mutant)/' "${specs[0]%.scm}.verdict" >"$work/out/mutant.verdict"
		if scripts/spec-verdict.sh web "${specs[0]}" "$work/out/counter.web" "$work/out/mutant.verdict" 2>/dev/null; then
			echo "spec-web: the mutant (a changed golden line) was not killed" >&2
			exit 1
		fi
		echo "spec-web: mutant (a changed golden line of ${specs[0]}) killed"
	fi

	# served_mutant WHAT SPEC CHECK FILE OLD NEW: the runner of the specs, on a second server
	# whose tree links the real one's files but FILE with OLD made NEW (once): a file of
	# platforms/web/www (test-clock.js, test-ports.js, runtime.js), or the spec's app (built to
	# its wasm), or a package, or the web host's Zig (platforms/web/host/*.zig, or the shared
	# engine's, hostlib/engine/*.zig: the check host built from the copy, `web_host`, and the
	# spec's app on it), must fail SPEC first at a CHECK step, or with CHECK `error:TEXT` with an
	# `error` line that has TEXT (a spec the runner refuses before its steps).
	served_mutant() {
		local sapp what=$1 spec=$2 check=$3 file=$4 old=$5 new=$6 name m port2 srv srv_port rc own="" own_name="" from="" gen_app
		[ $prep != collect ] || { need_app "$spec"; return; }
		pick || return 0
		name=$(basename "$spec" .scm)
		# The spec's app: its `(app` line, or the app.roc of the example of a page spec (`(page "/NAME/`).
		sapp=$(app_of "$spec"); [ -n "$sapp" ] || sapp=examples/$(example_of "$spec")/app.roc
		m=$work/served-$name
		rm -rf "$m"
		mkdir -p "$m/platforms/web/www" "$m/build/$opt" "$m/src"
		ln -s "$root/examples" "$m/examples"
		for f in platforms/web/www/*; do ln -s "$root/$f" "$m/$f"; done
		[ $stripped = 0 ] || ln -sfn "$rt_stripped" "$m/platforms/web/www/runtime.js"
		ln -s "$root/packages" "$m/src/packages"
		ln -s "$root/platforms" "$m/src/platforms"
		case $file in
			platforms/web/www/*)
				dst=$m/$file
				need_app "$spec" other || exit 1
				own=$app_wasm own_name=$app_name
				;;
			packages/* | platforms/web/host/* | hostlib/engine/*)
				# The spec's app (one file) with the mutant package or host: copies, as roc follows a link to the real tree.
				rm "$m/src/packages" "$m/src/platforms"
				mkdir "$m/src/platforms"
				cp -r packages "$m/src/packages"
				cp -r platforms/web "$m/src/platforms/web"
				# The plugin platform, for an app with a Build.roc (a routed app's base, RT7): a copy too,
				# as its runner imports the app's Build.roc, which must be under its tree.
				cp -r platforms/plugin "$m/src/platforms/plugin"
				case $file in hostlib/*) cp -r hostlib "$m/src/hostlib" ;; *) ln -s "$root/hostlib" "$m/src/hostlib" ;; esac
				mkdir -p "$m/src/$(dirname "$sapp")"
				cp "$sapp" "$m/src/$sapp"
				# The files beside the app: a .roc module as a copy (roc refuses an import that a link takes out
				# of the copy's tree, and a plugin runner imports Build.roc from under it, RT7), the rest as links.
				for f in "$(dirname "$sapp")"/*; do [ -e "$m/src/$f" ] || case $f in *.roc) cp "$f" "$m/src/$f" ;; *) ln -s "$root/$f" "$m/src/$f" ;; esac; done
				dst=$m/src/$file
				;;
			examples/*/.boink/*/*)
				# A module boink generates for a routed app (RT7: its Route.roc or Routes.roc): the app
				# staged by boink in the copy (its build writes .boink/APP/ there), the module mutated in
				# the stage, and the stage built by roc alone below (it has no routes/ of its own).
				gen_app=${file%%/.boink/*}
				mkdir -p "$m/src/$gen_app"
				cp "$gen_app/app.roc" "$m/src/$gen_app/app.roc"
				for f in "$gen_app"/*; do [ -e "$m/src/$f" ] || case $f in */Build.roc) cp "$f" "$m/src/$f" ;; *) ln -s "$root/$f" "$m/src/$f" ;; esac; done
				scripts/roc-build-app.sh "$roc" "$opt" "$m/src/$gen_app/app.roc" "$m/stage.wasm" >"$work/out/served-$name.stage" 2>&1 ||
					{ cat "$work/out/served-$name.stage" >&2; echo "spec-web: the app of the mutant ($what) was not staged" >&2; exit 1; }
				# The stage's .boink texts (Routes.boink) go: roc builds the Roc that boink made of them.
				rm -f "$m/src/${file%/*}"/*.boink
				dst=$m/src/$file
				mv "$dst" "$dst.staged"
				from=$dst.staged
				;;
			*)
				mkdir -p "$m/src/$(dirname "$file")"
				dst=$m/src/$file
				# The app's own files beside it (an imported stylesheet, its modules): a .roc file as a
				# copy, as roc refuses an import that a link takes out of the copy's tree (a mutant of a
				# module beside the app, which then builds the app).
				for f in "$(dirname "$file")"/*; do [ "$f" = "$file" ] || case $f in *.roc) cp "$f" "$m/src/$f" ;; *) ln -s "$root/$f" "$m/src/$f" ;; esac; done
				;;
		esac
		for f in "$site/build/$opt"/*; do ln -s "$f" "$m/build/$opt/${f##*/}"; done
		# The spec's own app where another of its name is on the site (need_app).
		[ -z "$own" ] || ln -sfn "$own" "$m/build/$opt/$own_name.wasm"
		rm -f "$dst"
		python3 -I - "${from:-$file}" "$dst" "$old" "$new" <<-'PY' || exit 1
			import sys
			src, dst, old, new = sys.argv[1:]
			s = open(src).read()
			assert s.count(old) == 1, "the mutant does not apply (" + src + " changed): " + old
			open(dst, "w").write(s.replace(old, new))
		PY
		if [ $stripped = 1 ] && [ "$file" = platforms/web/www/runtime.js ]; then
			# Mutate, then strip: the mutant must still change the runtime.js a release ships.
			node scripts/strip-js-comments.mjs "$dst" "$dst.stripped" && mv "$dst.stripped" "$dst" ||
				{ echo "spec-web: the mutant runtime.js ($what) was not stripped" >&2; exit 1; }
			! cmp -s "$dst" "$rt_stripped" || { echo "spec-web: the mutant ($what) does not change the stripped runtime.js" >&2; exit 1; }
		fi
		if [ "$dst" != "$m/$file" ]; then
			local app src=$dst
			case $file in
				platforms/web/host/* | hostlib/engine/*)
					web_host "$m/src/platforms/web" "$m/host" >"$work/out/served-$name.host" 2>&1 ||
						{ cat "$work/out/served-$name.host" >&2; echo "spec-web: the mutant host ($what) did not build" >&2; exit 1; }
					file=$sapp
					src=$m/src/$file
					;;
				packages/*)
					file=$sapp
					src=$m/src/$file
					;;
				examples/*/.boink/*/*)
					src=$m/src/${file%/*}/app.roc
					file=$sapp
					;;
				*.roc)
					# A module beside the app: the app builds.
					if [ "$file" != "$sapp" ] && [ "$(dirname "$file")" = "$(dirname "$sapp")" ]; then
						file=$sapp
						src=$m/src/$file
					fi
					;;
			esac
			app=$(basename "${file%/app.roc}" .roc)
			rm -f "$m/build/$opt/$app.wasm"
			scripts/roc-build-app.sh "$roc" "$opt" "$src" "$m/build/$opt/$app.wasm" >"$work/out/served-$name.build" 2>&1 ||
				{ cat "$work/out/served-$name.build" >&2; echo "spec-web: the mutant app ($what) did not build" >&2; exit 1; }
		fi
		serve_on "$m" $((${JOY_E2E_URL##*:} + 1)) "$work/out/served-$name.log" || { echo "spec-web: the mutant server ($what) did not start" >&2; exit 1; }
		port2=$srv_port
		JOY_E2E_URL="http://127.0.0.1:$port2" scripts/mutant-cap.sh "$mutant_mem" -- timeout 120 "$runner" "$spec" >"$work/out/$name.served" 2>"$work/out/$name.served.err"
		rc=$?
		kill $srv 2>/dev/null
		wait $srv 2>/dev/null
		if [ $rc = 99 ]; then
			echo "spec-web: mutant ($what) killed by its memory cap ($mutant_mem)"
			return
		fi
		[ $rc -le 1 ] || { cat "$work/out/$name.served.err" >&2; echo "spec-web: the runner on the mutant server ($what) did not run (exit $rc)" >&2; exit 1; }
		if scripts/spec-verdict.sh web "$spec" "$work/out/$name.served" 2>/dev/null; then
			echo "spec-web: the mutant ($what) was not killed" >&2
			exit 1
		fi
		local first
		first=$(grep -m1 -E '^(fail|error) ' "$work/out/$name.served")
		case $check in
			error:*) [[ $first == error\ * && $first == *"${check#error:}"* ]] ;;
			*) grep -q "^fail [0-9]* $check " <<<"$first" ;;
		esac ||
			{ echo "spec-web: the mutant ($what) was not killed at $check: $first" >&2; exit 1; }
		echo "spec-web: mutant ($what) killed: $(sed 's/ # .*//' <<<"$first")"
	}
	# web_host WEB WORK: the check host (zig build's targets/wasm32/host.wasm: debug, sets, the
	# live hostlib) from WEB/host/host.zig into WEB/targets/wasm32/host.wasm, by zig build-obj with
	# the flags of build.zig (the same bytes from the same source), its cache in WORK.
	web_host() {
		local web=$1 w=$2 t=(-target wasm32-freestanding -mcpu baseline+simd128 -OReleaseSmall -fPIC)
		mkdir -p "$w"
		printf 'pub const small_buffers: bool = false;\npub const track_live: bool = true;\npub const block_header: bool = true;\n' >"$w/build_options.zig"
		printf 'pub const debug: bool = true;\npub const gates: bool = false;\npub const sets: bool = true;\n' >"$w/boink_options.zig"
		rm -f "$web/targets/wasm32/host.wasm"
		timeout 300 "${ZIG:-$root/tools/zig/zig}" build-obj --cache-dir "$w/cache" -ffunction-sections -fdata-sections -fcompiler-rt \
			"${t[@]}" --dep hostlib --dep boink_options -Mroot="$web/host/host.zig" \
			"${t[@]}" --dep build_options -Mhostlib="$web/../../hostlib/root.zig" \
			"${t[@]}" -Mbuild_options="$w/build_options.zig" \
			"${t[@]}" -Mboink_options="$w/boink_options.zig" \
			--name host -femit-bin="$web/targets/wasm32/host.wasm"
	}
	# TW1: the host that gives the stack back only in `task_abort`. A task that resumes before
	# the abort of a task that trapped fails the check in `waitEnd` (task_trap.scm); a task that
	# starts before it leaves the stack pointer low, so an older task traps at its resume
	# (task_trap_window.scm).
	served_mutant 'a resume before the abort keeps the trapped stack' tests/spec/specs/task_trap.scm expect-task-error platforms/web/host/host.zig $'    idleStack();\n    // A resume inside another call' '    // A resume inside another call'
	served_mutant 'a start before the abort runs on the trapped stack' tests/spec/specs/task_trap_window.scm expect-task-error platforms/web/host/host.zig $'    if (DEBUG and IN_IO) nestedTask();\n    idleStack();' '    if (DEBUG and IN_IO) nestedTask();'
	# RT14, the delayed await (tests/spec/specs/await_delay.scm): an engine whose settle in the
	# minimum swaps the part in at once (the pending part leaves at 200 ms), and one that mounts
	# the pending part at once on a restart (the old results blink).
	served_mutant 'a delayed await without its minimum' tests/spec/specs/await_delay.scm expect-count hostlib/engine/engine.zig $'                2 => {\n                    if (st.delay.table) |old| dropTable(old);\n                    st.delay.table = t;\n                    return true;\n                },' '                2 => st.delay = .{},'
	served_mutant 'a delayed await without its delay on a restart' tests/spec/specs/await_delay.scm expect-count hostlib/engine/engine.zig 'if (ms > 0 and !(HYDRATE and EPOCH <= 1)) {' 'if (ms > 0 and !(HYDRATE and EPOCH <= 1) and !refresh) {'
	# F4, the task modes (examples/structured_l3): `first!` that starts a second task while one runs
	# under its key (newest wins), `Fut.cancel!` that cancels its caller's whole tree, and a root
	# task that its row's removal cancels (the root owner of kind 65 ignored).
	served_mutant 'first! cancels the running task' examples/structured_l3/specs/structured.scm expect-text platforms/web/www/runtime.js 'if (first) return 7; else cancelTask(old);' 'cancelTask(old);'
	served_mutant 'Fut.cancel! cancels all' examples/structured_l3/specs/structured.scm expect-text platforms/web/host/host.zig '_ = task_ctl(@truncate(num), 1);' '_ = task_ctl(CUR_TASK, 1);'
	# F3, the directives of kind 1 (tests/spec/fetch_directives.scm): `boink-redirect` dropped
	# (Error follows the redirect), `boink-init` spread after the explicit options (its method
	# wins), no final URL, no opaque status. (A `boink-` line sent as a header: F1's mutant of
	# upload.scm, below.)
	served_mutant 'redirect error follows the redirect' tests/spec/specs/fetch_directives.scm until platforms/web/www/runtime.js 'redirect: d.redirect, ' ''
	served_mutant 'boink-init spread after the explicit options' tests/spec/specs/fetch_directives.scm until platforms/web/www/runtime.js 'const opts = { ...(d.init && JSON.parse(d.init)), method: first.slice(0, sp), headers, credentials: d.credentials, redirect: d.redirect, signal: ac.signal, body: d.file ? fileBody(d.file) : c.length ? c : null };' 'const opts = { method: first.slice(0, sp), headers, credentials: d.credentials, redirect: d.redirect, signal: ac.signal, body: d.file ? fileBody(d.file) : c.length ? c : null, ...(d.init && JSON.parse(d.init)) };'
	served_mutant 'boink-url not reported after a redirect' tests/spec/specs/fetch_directives.scm until platforms/web/www/runtime.js "['boink-url', r.url]" "['boink-url', '']"
	served_mutant 'an opaque response is not status 4' tests/spec/specs/fetch_directives.scm until platforms/web/www/runtime.js "r.type[0] == 'o' ? 4 : r.status" 'r.status'
	served_mutant 'an ended task keeps its key' examples/structured_l3/specs/structured.scm expect-text platforms/web/www/runtime.js '    if (t.key !== null && taskKeys.get(t.key) === t.id) taskKeys.delete(t.key);' ''
	served_mutant 'a root task goes with its row' examples/structured_l3/specs/structured.scm expect-text platforms/web/host/host.zig $'        if (kind == 165) {\n            ROOT_NEXT = true;\n' $'        if (kind == 165) {\n'
	clock=platforms/web/www/test-clock.js
	served_mutant 'the test clock without its seek' tests/parity/specs/anim_clock.scm expect-css $clock 'else a.currentTime = t;' ';'
	served_mutant 'the test clock without its frame count' tests/parity/specs/frame_tween.scm expect-frames $clock '      frames++;' ''
	served_mutant 'the test clock without its pending frames' tests/parity/specs/frame_tween.scm expect-animating $clock 'animating: () => raf.size > 0 ||' 'animating: () =>'
	# KE1: the key rule of runtime.js (keys.scm, .tmp/design/keyshape.md 8.7 lines 10, 11, 4 and 7).
	served_mutant 'a key of a composition that reaches the handler' tests/spec/specs/keys.scm expect-text platforms/web/www/runtime.js "if ((e.type === 'keydown' || e.type === 'keyup') && composingKey(e)) return;" ''
	served_mutant 'a key of a composition that reaches a window subscription' tests/spec/specs/keys.scm expect-text platforms/web/www/runtime.js "if (e.type.startsWith('key') && composingKey(e)) return;" ''
	served_mutant 'AltGraph that keeps primary and alt' tests/spec/specs/keys.scm expect-text platforms/web/www/runtime.js "const altgraph = !apple && e.getModifierState?.('AltGraph');" 'const altgraph = false;'
	served_mutant 'a non-Latin letter under Primary that stays' tests/spec/specs/keys.scm expect-text platforms/web/www/runtime.js "/^Key[A-Z]\$/.test(e.code)) k = e.code[3].toLowerCase();" "/^Key[A-Z]\$/.test(e.code)) k = k;"
	served_mutant "the digit row under Primary that gives the layout's character" tests/spec/specs/keys.scm expect-text platforms/web/www/runtime.js '/^Digit[0-9]$/.test(e.code)) k = e.code[5];' '/^Digit[0-9]$/.test(e.code)) k = k;'
	# RT4: the web router host (router.js, runtime.js's add-on loader; router.scm). A link click
	# that is not intercepted loads the page, a popstate that ignores the entry's index leaves the
	# app's index where it was, a Back that restores no scroll leaves the window at the top, a
	# `javascript:` href that is not refused runs its script, and a command that waits for no load
	# (the `start` and `replace` of init!) is lost.
	served_mutant 'a link click is not intercepted' tests/spec/specs/router.scm expect-text platforms/web/www/router.js $'    e.preventDefault();\n    move(\'push\', to);' '    ;'
	served_mutant 'a popstate ignores the index of its entry' tests/spec/specs/router.scm expect-text platforms/web/www/router.js "land('pop', i ?? at);" "land('pop', at);"
	served_mutant 'a Back restores no scroll' tests/spec/specs/router.scm expect-scroll platforms/web/www/router.js "if (kind === 'pop' && restore()) {" 'if (false) {'
	served_mutant 'a javascript: URL is followed' tests/spec/specs/router.scm click platforms/web/www/router.js 'if (/^https?:$/.test(t.protocol) || t.protocol === location.protocol) return t;' 'return t;'
	# W4: `Post` and mail on the web (game.js, jobs.js), on tests/spec/specs/service_frame.scm.
	sf=tests/spec/specs/service_frame.scm
	served_mutant 'the posts of a frame are not sent' $sf expect-text platforms/web/www/game.js 'for (const [port, stamp, bytes] of posts) send(port, stamp, frame, bytes);' ''
	served_mutant 'posts of a render pass in an arrival list are sent' $sf expect-text platforms/web/www/game.js 'ok && !pass ? posts : []' 'posts'
	served_mutant 'mail starts no arrival turn' $sf expect-text platforms/web/www/game.js $'      arrive();\n    };' '    };'
	served_mutant 'a refused post gets no answer' $sf expect-text platforms/web/www/game.js 'r?.then ? r.then(give) : setTimeout(give, 0, [12]);' 'r?.then && r.then(give);'
	served_mutant 'no ServiceBehind report' $sf expect-text platforms/web/www/jobs.js 'hub.behind?.(port, sv.waits.length);' ''
	served_mutant 'ServiceBehind told twice' $sf expect-text platforms/web/www/jobs.js 'sv.told = true;' ''
	served_mutant 'no ServiceLost report' $sf expect-text platforms/web/www/jobs.js 'hub.lost?.(port, why);' ''
	served_mutant 'a reset replaces with the first URL' tests/spec/specs/router.scm expect-text platforms/web/www/router.js "move('replace', rest.at(-1))" "move('replace', rest[0])"
	served_mutant 'a command before the add-on is ready is dropped' tests/spec/specs/router.scm expect-current-location platforms/web/www/runtime.js "outPorts.set('boink.nav', nav);" "outPorts.set('boink.nav', (v) => { nav.f ??= addon('router').then((m) => ((nav.ready = 1), m.router(sendPort, root))); if (nav.ready) nav(v); });"
	# F1, router.js. B1 (router_fragment.scm): a fragment move of the browser that is taken for the
	# Back of the old entry (the app hears `pop` with the old index), a fragment link that saves no
	# scroll of the page it leaves, and a new entry that gets no index. B2 (router_transitions.scm):
	# a skipped transition that rejects `ready` unhandled, and a router that hides every rejection of
	# the transition, a failure of its own callback too. B8 (router_restore.scm): a second restore that
	# ignores a scroll of the window, one that ignores a scroll of a box, one that never runs (the
	# late layout), and one that always runs (the old code).
	served_mutant 'a fragment move of the browser is a Back to the old entry' tests/spec/specs/router_fragment.scm expect-text platforms/web/www/router.js "if (i === undefined && !hash) {" 'if (false) {'
	served_mutant 'a fragment link that saves no scroll' tests/spec/specs/router_fragment.scm expect-scroll platforms/web/www/router.js 'a.search === location.search && !leaves[2]) return mark();' 'a.search === location.search && !leaves[2]) return;'
	served_mutant 'a fragment entry with no index of its own' tests/spec/specs/router_fragment.scm back platforms/web/www/router.js "history.replaceState({ i: ++at }, '');" '++at;'
	served_mutant 'the same fragment link again is a new entry' tests/spec/specs/leave_fragment_twice.scm expect-current-location platforms/web/www/router.js "if (here() === url) return void history.replaceState({ i: at }, '');" ''
	served_mutant 'a scroll of the router on the browser move to a fragment' tests/spec/specs/router_fragment.scm host platforms/web/www/router.js 'else if (target && !browser) target.scrollIntoView' 'else if (target) target.scrollIntoView'
	served_mutant 'a skipped view transition that rejects unhandled' tests/spec/specs/router_transitions.scm host platforms/web/www/router.js 'document.startViewTransition(run).ready.catch(() => {});' 'document.startViewTransition(run);'
	served_mutant 'every rejection of a view transition hidden' tests/spec/specs/router_transitions.scm host platforms/web/www/router.js 'document.startViewTransition(run).ready.catch(() => {});' '((t) => Promise.allSettled([t.ready, t.finished, t.updateCallbackDone]))(document.startViewTransition(run));'
	served_mutant 'a second restore that ignores a scroll of the window' tests/spec/specs/router_restore.scm expect-scroll platforms/web/www/router.js "y === [scrollX, scrollY] + '' && els.every(" 'els.every('
	served_mutant 'a second restore that ignores a scroll of a box' tests/spec/specs/router_restore.scm expect-rect platforms/web/www/router.js "y === [scrollX, scrollY] + '' && els.every(([el, l, t]) => !el.isConnected || (el.scrollLeft === l && el.scrollTop === t)) && restore()" "y === [scrollX, scrollY] + '' && restore()"
	served_mutant 'a second restore that never runs' tests/spec/specs/router_restore.scm expect-scroll platforms/web/www/router.js "y === [scrollX, scrollY] + '' && els.every(([el, l, t]) => !el.isConnected || (el.scrollLeft === l && el.scrollTop === t)) && restore()" 'false'
	served_mutant 'a second restore that always runs' tests/spec/specs/router_restore.scm expect-rect platforms/web/www/router.js "y === [scrollX, scrollY] + '' && els.every(([el, l, t]) => !el.isConnected || (el.scrollLeft === l && el.scrollTop === t)) && restore()" 'restore()'
	# RT11: `<boink:leave>` (leave.scm): guards that hold every part of the URL (the counts not per
	# level: a query push under a Path guard is held), a guard that holds only its own part (the
	# Fragment guard alone lets a path push go), a page that never asks at its close (no
	# `beforeunload`), a `proceed` that the guard holds again, a fragment-only Back that is not held,
	# and a fragment link of the same page that router.js leaves to the browser under a Fragment guard.
	served_mutant 'guards that hold every part of the URL' tests/spec/specs/leave.scm expect-current-location platforms/web/www/router.js 'leaves.some((n, l) => n && l >= part(to))' 'leaves.some((n) => n)'
	served_mutant 'a guard that holds only its own part' tests/spec/specs/leave.scm expect-text platforms/web/www/router.js 'leaves.some((n, l) => n && l >= part(to))' 'leaves.some((n, l) => n && l === part(to))'
	served_mutant 'a page that never asks at its close' tests/spec/specs/leave.scm expect-held platforms/web/www/router.js "addEventListener('beforeunload', unload);" 'void unload;'
	served_mutant 'a proceed that the guard holds again' tests/spec/specs/leave.scm expect-text platforms/web/www/router.js $'      free = held;\n      held = 0;\n      free?.();' $'      const run = held;\n      held = 0;\n      run?.();'
	served_mutant 'a fragment-only Back that is not held' tests/spec/specs/leave.scm expect-text platforms/web/www/router.js "i !== at && holds('pop'," "i !== at && part(here()) < 2 && holds('pop',"
	served_mutant 'a fragment link left to the browser under a Fragment guard' tests/spec/specs/leave.scm expect-text platforms/web/www/router.js 'a.search === location.search && !leaves[2]) return mark();' 'a.search === location.search) return mark();'
	# EV2: the pointer events of runtime.js and pointer.js (pointer.scm, pointer_values.scm,
	# pointer_web.scm; ev-events.md 9): a finger that has hover, `local` of the target, Control not
	# primary off Apple, a wheel of lines not in px, a wheel listener that never holds the scroll,
	# a click of a key at the origin, a toggle's change before its input (G3), its click not held
	# after its change (G4), a prevented click that toggles (G5), a label's click that runs the
	# handlers twice (G6), a lost capture with no pointercancel (G7), a finger's implicit capture
	# kept, no long press, no samples, a click count always one; a prevented click
	# and one of a selected radio button that wait for a task (R-b, R-c, checked in the click's
	# task), a held click that the next action's handlers pass (R-d).
	served_mutant $'a finger that keeps its hover' tests/spec/specs/pointer.scm expect-text platforms/web/www/runtime.js $'    if (hover && e.pointerType === \'touch\') return;\n' $''
	served_mutant $'local in the box of the target' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/runtime.js $'const r = boxOf(n);' $'const r = boxOf(t);'
	served_mutant $'Control that is not primary' tests/spec/specs/pointer.scm expect-text platforms/web/www/runtime.js $'(apple ? e.metaKey : e.ctrlKey) | (e.shiftKey << 1)' $'e.metaKey | (e.shiftKey << 1)'
	served_mutant $'a wheel of lines not scaled' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/runtime.js $'e.deltaMode === 1 ? parseFloat(s.lineHeight) || parseFloat(s.fontSize) * 1.2 : ' $''
	served_mutant $'a wheel listener always passive' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/runtime.js $'passive: type === \'wheel\' && !hard' $'passive: type === \'wheel\''
	served_mutant $'a click of a key at the origin' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/runtime.js $'const x = key ? k.left + k.width / 2 : e.clientX;' $'const x = e.clientX;'
	served_mutant $'a toggle\'s change before its input' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/runtime.js $'    const path = e.composedPath();\n    const from' $'    const path = e.composedPath();\n    if (e.type === \'input\' && /^(checkbox|radio)$/.test(t.type)) return void setTimeout(() => handle(e, \'input\', t, path.slice(path.indexOf(t)), true));\n    const from'
	served_mutant $'a toggle\'s click not held' tests/spec/specs/pointer_values.scm expect-text platforms/web/www/runtime.js $'    if (type === \'click\' && !(flags & 8) && /^(checkbox|radio)$/' $'    if (false && type === \'click\' && !(flags & 8) && /^(checkbox|radio)$/'
	served_mutant $'a prevented click that toggles' tests/spec/specs/pointer_values.scm expect-text platforms/web/www/runtime.js $'    if (flags & 8) e?.preventDefault();' $'    if (flags & 8 && type !== \'click\') e?.preventDefault();'
	served_mutant $'a label\'s click that reaches the handlers' tests/spec/specs/pointer_web.scm host platforms/web/www/runtime.js $'    if (label && nameOf(label) === \'label\' && label.control && !label.control.disabled) return;\n' $''
	served_mutant $'a lost capture with no pointercancel' tests/spec/specs/pointer.scm expect-text platforms/web/www/pointer.js $'    handle(e, \'pointercancel\', n, up(n), true);\n' $''
	served_mutant $'a finger\'s implicit capture kept' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/pointer.js $'    } else if (e.pointerType === \'touch\' && e.target.hasPointerCapture?.(e.pointerId)) e.target.releasePointerCapture(e.pointerId);\n' $'    }\n'
	served_mutant $'no long press' tests/spec/specs/pointer.scm expect-text platforms/web/www/pointer.js $'if (e.pointerType === \'touch\' && scan(path, \'contextmenu\', true)?.length) {' $'if (false) {'
	served_mutant $'the samples of a move dropped' tests/spec/specs/pointer_web.scm expect-text platforms/web/www/runtime.js $'(flags & 2 && hooks ? hooks.samples(e, n) : \'\')' $'\'\''
	served_mutant $'a click count always one' tests/spec/specs/pointer.scm expect-text platforms/web/www/runtime.js $'/click/.test(type) ? (key ? 1 : e.detail) : 0' $'/click/.test(type) ? 1 : 0'
	served_mutant $'a prevented click that waits for a task' tests/spec/specs/pointer_web.scm host platforms/web/www/runtime.js $'    if (type === \'click\' && !(flags & 8) && /^(checkbox|radio)$/' $'    if (type === \'click\' && /^(checkbox|radio)$/'
	served_mutant $'a selected radio button whose click waits' tests/spec/specs/pointer_web.scm host platforms/web/www/runtime.js $' && !(t.type === \'radio\' && t[MODEL]?.checked)' $''
	served_mutant $'a held click not run before the next event' tests/spec/specs/pointer_web.scm host platforms/web/www/runtime.js $'    if (heldClick && !(heldClick.t === t && (type === \'input\' || type === \'change\'))) runHeld();\n' $''
	# RT10: `<boink:title>`: the last mounted title shows (title.scm).
	served_mutant 'the first mounted title wins' tests/spec/specs/title.scm expect-document-title platforms/web/www/runtime.js $'.at(-1)[0];\n    gone = 0;' $'[1]?.[0] ?? titles[0][0];\n    gone = 0;'
	served_mutant 'a title that is not restored when its node goes' tests/spec/specs/title.scm expect-document-title platforms/web/www/runtime.js $'    if (gone) showTitle();\n  }\n\n  // Modes of' $'  }\n\n  // Modes of'
	served_mutant 'a title whose text changed jumps to the top' tests/spec/specs/title.scm expect-document-title platforms/web/www/runtime.js 'const t = gone || [];' 'const t = [];'
	# SP4a: the web host line `resub` (platforms/web/www/test-resub.js) that replays nothing:
	# the scheme subscription sends no second first value, so the log lacks its last entry.
	served_mutant 'the resub hook replays nothing' tests/parity/specs/media_resub.scm expect-text platforms/web/www/test-resub.js 'app.devApply(() => { R.ops = [ptr, w.length]; return true; });' ''
	# SP5 (BOINK_SPECS 6.22): the HTTP stubs of the page (platforms/web/www/test-http.js). A stub that
	# answers at once whatever its `:after` fails the first `expect-text` of fetch_stub.scm that waits for
	# the clock; a header match that ignores the value fails the step that expects no request with
	# another value of x-trace.
	served_mutant 'a web stub ignores :after' tests/spec/specs/fetch_stub.scm expect-text platforms/web/www/test-http.js 'timer = setTimeout(answer, hit.after ?? 0);' 'timer = setTimeout(answer, 0);'
	served_mutant 'the header match ignores the value' tests/spec/specs/fetch_stub.scm expect-request platforms/web/www/test-http.js "m.toLowerCase() === n.toLowerCase() && w === v" 'm.toLowerCase() === n.toLowerCase()'
	# KB1: the render law leaves out a details' `open` only: comparing it again fails the
	# details spec at its first law check after a toggle; leaving out `open` of every element
	# lets the dialog that its form closed pass the law (dialog_law.scm).
	served_mutant 'the law compares a details open' tests/parity/specs/details.scm expect-law platforms/web/www/runtime.js " && (a.name !== 'open' || nameOf(c) !== 'details')" ''
	served_mutant 'the law leaves out open on every element' tests/parity/specs/dialog_law.scm expect-law-fail platforms/web/www/runtime.js "(a.name !== 'open' || nameOf(c) !== 'details')" "a.name !== 'open'"
	while IFS='|' read -r -u 3 spec old new check what; do
		case $spec in '#'* | '') continue ;; esac
		served_mutant "$what" "$spec" "$check" "$(app_of "$spec")" "$old" "$new"
	done 3<scripts/spec-parity-mutants.txt
	# SP5j: the stopwatch app that keeps its laps under another key, whose Reset removes
	# another key, whose init! reads another key.
	sw_app=examples/stopwatch_l3/app.roc
	served_mutant 'the app stores its laps under another key' $sw/start-stop-reset.scm expect-storage $sw_app 'Stored.local("laps", Codec.text)' 'Stored.local("lap", Codec.text)'
	served_mutant 'Reset removes another key' $sw/start-stop-reset.scm expect-no-storage $sw_app 'ctx.forget!(laps_store, ' 'ctx.forget!(Stored.local("lap", Codec.text), '
	served_mutant 'init! reads another key' $sw/reload.scm expect-count $sw_app 'ctx.load!(laps_store,' 'ctx.load!(Stored.local("lap", Codec.text),'
	# JF2: `javascript:` URLs (docs/RECIPES.md, "XSS"): runtime.js that refuses none in a hole, in
	# a template, that keeps the good value, that reads a tab as part of the
	# scheme; a static render that refuses none.
	served_mutant 'a hole refuses no URL' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js 'if (refuses(name, s, nameOf(n))) {' 'if (false) {'
	served_mutant 'a template refuses no URL' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js 'if (!inert && refuses(a[1], v, tag)) continue;' ''
	served_mutant 'a refused URL keeps the one before' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js 'dropAttr(n, name);' ''
	served_mutant 'runtime.js keeps tabs in a scheme' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js 'v.replace(/[\t\n\r]/g, '\'\'')' 'v'
	served_mutant 'the static render refuses no URL' tests/spec/specs/urls.scm expect-law packages/core/View.roc 'Pair(n, v) => !View.refuses(tag, n, v)' 'Pair(n, _) => n != ""'
	# XS1: the text of an event handler, in runtime.js (none refused; one case only; a flag) and
	# in the static render (none refused; a flag).
	served_mutant 'runtime.js writes handler texts' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js '/^on[a-z]/i.test(name) || ' ''
	served_mutant 'runtime.js refuses handler texts in lower case only' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js '/^on[a-z]/i.test' '/^on[a-z]/.test'
	served_mutant 'a flag refuses no handler' tests/spec/specs/urls.scm expect-law platforms/web/www/runtime.js "if (refuses(name, '')) break;" ''
	served_mutant 'the static render writes handler texts' tests/spec/specs/urls.scm expect-law packages/core/View.roc '=> c >= '"'a'"' and c <= '"'z'" '=> c == 0'
	served_mutant 'a flag of the static render refuses no handler' tests/spec/specs/urls.scm expect-law packages/core/View.roc 'Bare(n) => !View.refuses(tag, n, "")' 'Bare(_) => Bool.True'
	# The properties that a page writes: any name, for a property and for a flag; none. Since JF1
	# the mount writes a false flag (a flag of any name then writes "false" into the text sinks)
	# and a select's value is its option's `selected`, so the law at the mount kills both.
	served_mutant 'a property of any name is written' tests/spec/specs/props.scm expect-count platforms/web/www/runtime.js 'if (op === PROP && PROPS.has(name) && ' 'if (op === PROP && '
	served_mutant 'a flag of any property is written' tests/spec/specs/props.scm expect-law platforms/web/www/runtime.js 'if (PROPS.has(name)) Reflect' 'if (name in n) Reflect'
	served_mutant 'no property is written' tests/spec/specs/props.scm expect-law platforms/web/www/runtime.js 'if (op === PROP && PROPS.has(name) && ' 'if (false && '
	served_mutant 'no flag property is written' tests/spec/specs/props.scm expect-checked platforms/web/www/runtime.js 'if (PROPS.has(name)) Reflect.set(n, name, on);' ''
	# A style hole: the engine and the static render that keep what is no one declaration.
	served_mutant 'the static render keeps every style declaration' tests/spec/specs/styles.scm expect-law packages/core/Css.roc '!n.is_empty() and n.all(is_word) and check(value.to_utf8()) == Ok({})' 'check(value.to_utf8()) == Ok({}) or !n.is_empty() or name == value'
	served_mutant 'the static render keeps a declaration with any name' tests/spec/specs/styles.scm expect-law packages/core/Css.roc 'n.all(is_word) and ' 'n.all(|c| c < 0x80) and '
	served_mutant 'the static render reads no url token' tests/spec/specs/styles.scm expect-law packages/core/Css.roc 'if ($match == 3)' 'if ($match == 4)'
	served_mutant 'the static render keeps a function whose name ends in url' tests/spec/specs/styles.scm expect-law packages/core/Css.roc 'if before > 0 {' 'if before > 99 {'
	# Names: the engine is held to the static render, so a mutant of it breaks the law, or the law
	# finds a name that it cannot build (the app does not mount).
	served_mutant 'the static render keeps every tag' tests/spec/specs/names.scm 'error:the app did not mount' packages/core/View.roc 'if (View.keeps_tag(tag)) tag else' 'if (tag != "") tag else'
	served_mutant 'the static render keeps every attribute name' tests/spec/specs/names.scm 'error:the app did not mount' packages/core/View.roc 'b.all(|c| c > '"' '"' and ' 'b.all(|c| c > '"' '"' or '
	served_mutant 'the static render keeps C1 controls' tests/spec/specs/names.scm expect-law packages/core/View.roc 'c < 0xA0' 'c < 0x80'
	served_mutant 'runtime.js ends an attribute name at any whitespace' tests/spec/specs/names.scm expect-law platforms/web/www/runtime.js 'const ATTRIBUTE = / ([^ =>]+)' 'const ATTRIBUTE = /\s+([^\s=>]+)'
	served_mutant 'runtime.js ends a tag at any whitespace' tests/spec/specs/names.scm expect-law platforms/web/www/runtime.js 'const TAG = /<([^ >]+)' 'const TAG = /<([^\s>]+)'
	# XS1 (d): void and raw text by the lowercased tag, in HTML only, in the reader and the static
	# render: each side by case, by namespace and the raw text that would end its element.
	served_mutant 'runtime.js reads void by the printed tag' tests/spec/specs/markup.scm expect-law platforms/web/www/runtime.js 'VOID.has(nameOf(el))' 'VOID.has(tag)'
	served_mutant 'runtime.js ends raw text at a lower-case end tag only' tests/spec/specs/markup.scm expect-law platforms/web/www/runtime.js "RegExp(\`</\${nameOf(top)}\`, 'i')" "RegExp(\`</\${nameOf(top)}\`)"
	served_mutant 'runtime.js reads raw text in any namespace' tests/spec/specs/markup.scm expect-absent platforms/web/www/runtime.js 'top !== frag && nsOf(top) === HTML_NS && ' 'top !== frag && '
	served_mutant 'the static render: raw text in any namespace' tests/spec/specs/markup.scm expect-law packages/core/View.roc '} else if own == Html and View.is_raw_text(tag) {' '} else if View.is_raw_text(tag) {'
	served_mutant 'the static render: void by the exact tag' tests/spec/specs/markup.scm expect-law packages/core/View.roc 'ns == Html and is_void(tag.with_ascii_lowercased())' 'ns == Html and is_void(tag)'
	served_mutant 'the static render writes a raw text that ends its element' tests/spec/specs/markup.scm expect-law packages/core/View.roc 'if (View.ends_raw(tag, joined)) acc else joined' 'if (View.ends_raw(tag, "")) acc else joined'
	# TR1: the template reader of runtime.js and its ref walk, one mutant each: the walk past a
	# template's content, an unchecked walk, a missing tag name read as none, and each place
	# where the end of the input ends what it is in (as before: indexOf -1, a reader that starts
	# again at the start, which the hook's step limit ends).
	served_mutant 'the ref walk does not step into a template' tests/spec/specs/template_reader.scm 'error:the app did not mount' platforms/web/www/runtime.js 'n = n && childrenOf(contentOf(n))[ix];' 'n = n && childrenOf(n)[ix];'
	served_mutant 'the ref walk is unchecked' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js 'if (!n) throw new Error(`boink: template ' 'if (false) throw new Error(`boink: template '
	served_mutant 'a < with no tag name is read' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js 'if (tag === undefined) throw' 'if (false) throw'
	served_mutant 'the end of the input does not end a value' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js '(?:="([^"]*)"?)?/y' '(?:="([^"]*)")?/y'
	served_mutant 'the end of the input does not end a comment' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js "const end = at('-->', i + 4);" "const end = html.indexOf('-->', i + 4);"
	served_mutant 'the end of the input does not end a tag' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js $'i = at(\'>\', i) + 1;\n      // The HTML parser drops' $'i = html.indexOf(\'>\', i) + 1;\n      // The HTML parser drops'
	served_mutant 'the end of the input does not end an end tag' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js $'stack.pop();\n      i = at(\'>\', i) + 1;' $'stack.pop();\n      i = html.indexOf(\'>\', i) + 1;'
	served_mutant 'the end of the input does not end the end tag of a raw text' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js "at('>', end)" "html.indexOf('>', end)"
	served_mutant 'an end tag with no open element closes the fragment' tests/spec/specs/template_reader.scm host platforms/web/www/runtime.js 'if (top !== frag) stack.pop();' 'stack.pop();'
	# XS1 (h): the law's parses are in an inert document: the HTML parser's (`checkNesting`) and the reader's (`build`).
	served_mutant 'the nesting parse is in the live document' tests/spec/specs/static_inert.scm host platforms/web/www/runtime.js $'const r = inert.createRange();\n    r.selectNodeContents(inert.createElementNS(root.namespaceURI, root.localName));' $'const r = document.createRange();\n    r.selectNodeContents(root);'
	served_mutant 'the law builds its view in the live document' tests/spec/specs/static_inert.scm host platforms/web/www/runtime.js 'const doc = inert ?? document;' 'const doc = document;'
	# RX1 (docs/BOINK_SPECS.md "Raw text"): the text children of a raw text element with a hole
	# among them are one text, written by the engine (compile.zig `rawGroup`, engine.zig
	# `writeRaw`) in order, after any of its holes changed; the static render's rule for them.
	served_mutant 'the engine makes no raw text group' tests/spec/specs/raw_text_web.scm 'error:the app did not mount' hostlib/engine/compile.zig 'if (b.raw != .none and try c.rawGroup(b, &cw, p, n)) {}' 'if (b.raw != .none and n > 255 and try c.rawGroup(b, &cw, p, n)) {}'
	served_mutant 'the engine writes a raw text group without its static text' tests/spec/specs/raw_text_web.scm expect-absent hostlib/engine/engine.zig '} else H.strOf(&o.a);' '} else "";'
	served_mutant 'the engine writes a raw text group for a change of its first op only' tests/spec/specs/raw_text_web.scm expect-absent hostlib/engine/engine.zig 'RAW_DIRTY = RAW_DIRTY or changed;' 'RAW_DIRTY = RAW_DIRTY or (changed and h.raw_at == 0);'
	served_mutant 'the static render leaves out one text of a raw text element with a hole' tests/spec/specs/raw_text_web.scm expect-law packages/core/View.roc 'View.raw_join(tag, cs.map(|c| render_raw(c, model, env, { ..mode, depth: mode.depth + 1 }, kids)), holed)' 'View.raw_join(tag, cs.map(|c| render_raw(c, model, env, { ..mode, depth: mode.depth + 1 }, kids)), holed and cs.is_empty())'
	# A form field's name that takes the place of a property of the form: the handlers, the marks
	# and the parent by name (the walk of the mutant ends after 99 steps), and a read or a write by
	# name in each part: the template, the insert, the write, the law, the animations, the effects.
	served_mutant 'handlers by name' tests/spec/specs/clobber.scm expect-text platforms/web/www/runtime.js 'const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = Array.from({ length: 7 }, Symbol);' 'const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = ['"'"'__boink'"'"', ...Array.from({ length: 6 }, Symbol)];'
	served_mutant 'the marks of a leave by name' tests/spec/specs/clobber.scm expect-text platforms/web/www/runtime.js 'const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = Array.from({ length: 7 }, Symbol);' 'const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = [Symbol(), '"'"'__boinkLeaving'"'"', ...Array.from({ length: 5 }, Symbol)];'
	served_mutant 'a title is not written (in a form with a field: the law reads it too)' tests/spec/specs/clobber.scm expect-law platforms/web/www/runtime.js 'if (refuses(name, s, nameOf(n))) {' 'if (refuses(name, s, nameOf(n)) || name === '"'"'title'"'"') {'
	served_mutant 'the marks of an animation by name' tests/spec/specs/clobber_dom.scm expect-text platforms/web/www/runtime.js 'const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = Array.from({ length: 7 }, Symbol);' 'const [HANDLERS, LEAVING, CLONE_OF, MOTION, PHASE_OF, FIXED, FLIPPED] = ['"'"''"'"', '"'"'Leaving'"'"', '"'"'Clone'"'"', '"'"'Motion'"'"', '"'"'Phase'"'"', '"'"'Fixed'"'"', '"'"'Flip'"'"'].map((k, i) => (i === 3 ? '"'"'__boink'"'"' + k : Symbol()));'
	served_mutant 'the template by name' tests/spec/specs/clobber_dom.scm 'error:the app did not mount' platforms/web/www/runtime.js '      appendTo(into, el);' '      into.append(el);'
	served_mutant 'an insert by name' tests/spec/specs/clobber_dom.scm 'error:the app did not mount' platforms/web/www/runtime.js 'else insertIn(parentOf(nodes[before]), node, nodes[before]);' 'else parentOf(nodes[before]).insertBefore(node, nodes[before]);'
	served_mutant 'the path of a template by name' tests/spec/specs/clobber_dom.scm 'error:the app did not mount' platforms/web/www/runtime.js 'n = n && childrenOf(contentOf(n))[ix];' 'n = n && contentOf(n).childNodes[ix];'
	served_mutant 'a write by name' tests/spec/specs/clobber_dom.scm 'error:the app did not mount' platforms/web/www/runtime.js '          setAttr(n, name, s);' '          n.setAttribute(name, s);'
	served_mutant 'the law by name' tests/spec/specs/clobber_dom.scm 'error:the app did not mount' platforms/web/www/runtime.js '[...attrsOf(c)]' '[...c.attributes]'
	served_mutant 'a removal of an attribute by name' tests/spec/specs/clobber_dom.scm expect-text platforms/web/www/runtime.js 'dropAttr(n, name);' 'n.removeAttribute(name);'
	served_mutant 'a FLIP by name' tests/spec/specs/clobber_dom.scm expect-law platforms/web/www/runtime.js 'const a = play(el, bind(' 'const a = el.animate(bind('
	served_mutant 'a removal by name' tests/spec/specs/clobber_dom.scm expect-text platforms/web/www/runtime.js 'for (const n of range(w[i++], w[i++])) removeNode(n);' 'for (const n of range(w[i++], w[i++])) n.remove();'
	served_mutant 'a focus by name' tests/spec/specs/clobber_dom.scm expect-text platforms/web/www/runtime.js '? focusHtml(el) : el.focus()' '? el.focus() : el.focus()'
	served_mutant 'the fields of a form by name' tests/spec/specs/clobber_dom.scm expect-text platforms/web/www/runtime.js 'fieldsOf(form) : []' '(form.elements ?? []) : []'
	served_mutant 'a walk by name' tests/spec/specs/clobber_walk.scm click platforms/web/www/runtime.js 'for (; n; n = parentOf(n)) if' 'for (; n; n = n.parentNode) if'
	# JF4: the handler modifiers dropped: a `|prevent` handler that does not call preventDefault
	# (the checkbox's `change` comes), a `|stop` handler that is not the last on the path.
	served_mutant 'a |prevent handler does not prevent' tests/parity/specs/mods_plain.scm expect-text platforms/web/www/runtime.js '    if (flags & 8) e?.preventDefault();' ''
	served_mutant 'a |stop handler is not the last' tests/parity/specs/mods_plain.scm expect-text platforms/web/www/runtime.js 'const hs = flags & 16 ? null : n[HANDLERS];' 'const hs = n[HANDLERS];'
	# FM10: the number field's bad-input marker dropped (bad text reads as empty, `Bind.entry`'s
	# `Empty`), and a `select multiple` that sends its first chosen value only.
	served_mutant 'the runtime drops the bad-input marker' tests/parity/specs/typed_binds.scm expect-text platforms/web/www/runtime.js "t?.validity?.badInput ? '\\x15' : " ''
	served_mutant 'select multiple sends the first choice only' tests/spec/specs/typed_multiple.scm expect-text platforms/web/www/runtime.js 't?.multiple && t.selectedOptions ?' 'false ?'
	# The decoder that takes a U+FEFF at the start of a string away.
	served_mutant 'the decoder drops U+FEFF' tests/spec/specs/bom.scm expect-count platforms/web/www/runtime.js 'new TextDecoder('"'"'utf-8'"'"', { ignoreBOM: true })' 'new TextDecoder()'
	served_mutant 'the parents by name' tests/spec/specs/clobber.scm expect-text platforms/web/www/runtime.js $'const path = e.composedPath();\n    const from' $'const path = []; for (let n = e.target; n && path.length < 99; n = n.parentNode) path.push(n);\n    const from'
	# SVG animation: the URL is followed by a click on the link, so each way that gets through
	# fails at its own link.
	served_mutant 'a template refuses no animated URL' tests/spec/specs/anim_urls.scm expect-document-title platforms/web/www/runtime.js 'refuses(a[1], v, tag)' 'refuses(a[1], v)'
	served_mutant 'a hole refuses no animated URL' tests/spec/specs/anim_urls.scm expect-document-title platforms/web/www/runtime.js 'refuses(name, s, nameOf(n))' 'refuses(name, s)'
	served_mutant 'runtime.js reads the first of the values only' tests/spec/specs/anim_urls.scm expect-document-title platforms/web/www/runtime.js '/(^|;)[' '/^['
	served_mutant 'runtime.js reads a tag with no prefix' tests/spec/specs/anim_urls.scm expect-law platforms/web/www/runtime.js '(^|:)(animate|set)' '^(animate|set)'
	served_mutant 'the static render refuses no animated URL' tests/spec/specs/anim_urls.scm expect-law packages/core/View.roc 'local == "animate" or local == "set"' 'local == "" and tag == ""'
	served_mutant 'the static render reads the first of the values only' tests/spec/specs/anim_urls.scm expect-law packages/core/View.roc 'v.split_on(";").any(is_script_url)' 'is_script_url(v)'
	# SP5e (BOINK_SPECS 6.15): the port hooks that record no send, that send no message, that
	# answer no port call; runtime.js whose first port is another, so the hooks find no Map of
	# outgoing ports (the runner's error line, not a wrong count); the test clock whose timeouts
	# never fire; the ports app that sends no level; the search app whose failed request does not
	# fail its task, and whose click task crashes at the third click.
	ports_js=platforms/web/www/test-ports.js
	served_mutant 'the port hooks record no send' examples/ports_l3/specs/ports.scm expect-port-sent $ports_js 'sent.push([name, String(value)]);' ''
	served_mutant 'the port hooks send no message' examples/ports_l3/specs/ports.scm emit-port $ports_js '      app.sendPort(name, value);' ''
	served_mutant 'the port hooks answer no call' examples/tasks_l3/specs/tasks_port.scm expect-text $ports_js "if (a && a[0] === 'reply') return a[1];" ''
	served_mutant 'the port hooks find no port map' examples/ports_l3/specs/ports.scm 'error:the port hooks found no port map' platforms/web/www/runtime.js "outPorts.set('boink.focus', (v) => {" "outPorts.set('boink.focus-moved', (v) => {"
	served_mutant 'the test clock fires no timeout' examples/debounce_l3/specs/debounce.scm expect-text $clock $'        timeouts.delete(id);\n        fire(t[1]);' ''
	served_mutant 'the ports app sends no level' examples/ports_l3/specs/ports.scm expect-port-sent examples/ports_l3/app.roc 'ctx.port_send!("level", (m + 1).to_str())' '{}'
	served_mutant 'a failed request does not fail its task' examples/search_l3/specs/search.scm until examples/search_l3/app.roc '_ = Http.get("/search/missing").send!(io, Http.as_text).map_err(|e| if (e == Canceled) Canceled else Failed(Http.message(e)))?' '_ = Http.get("/search/missing").send!(io, Http.as_text).map_err(|e| if (e == Canceled) Canceled else Failed(Http.message(e)))'
	served_mutant 'the click task crashes' examples/search_l3/specs/search.scm expect-no-task-errors examples/search_l3/app.roc $'\tio.write!(|m| { ..m, latest: "click ${n.to_str()}" })\n\tOk({})' $'\tio.write!(|m| { ..m, latest: "click ${n.to_str()}" })\n\tif n == 3 {\n\t\tcrash "count crashed"\n\t}\n\tOk({})'
	# SP5g (BOINK_SPECS 6.16), on examples/promises_l3/specs: the check host that never reads the
	# debug check's report (no broken promise is told), and the render law that never fails.
	ps=examples/promises_l3/specs
	served_mutant 'the debug check silenced' $ps/keys.scm expect-promise platforms/web/www/runtime.js 'const p = x.debug_report?.() ?? 0;' 'const p = 0;'
	served_mutant 'the law check silenced' $ps/scope.scm expect-law-fail platforms/web/www/runtime.js 'if (want !== got) {' 'if (false) {'
	# TC4: close_modal! that closes only a dialog that still has `open`: the update removed it
	# first, so the dialog stays modal, the page inert, and the second click on #open times out.
	served_mutant 'close_modal! keeps the open guard' examples/modal_l3/specs/modal.scm 'click css "#open"' platforms/web/www/runtime.js "d.open ||= d.matches(':modal')" 'd.open'
	# JF1: the form-field rules of runtime.js (docs/BOINK_CONSOLIDATE.md row JF1), one mutant each.
	e=tests/parity/specs
	rt=platforms/web/www/runtime.js
	served_mutant 'T3: no write-back' $e/edits_a2_refused_end.scm expect-value $rt '    if (own) showModel(field);' ''
	served_mutant 'B: a handler around the field answers' $e/edits_h3_wrapper_handler.scm expect-value $rt 'const own = found.some((h) => h[3] === field);' 'const own = true;'
	served_mutant 'S1: the selection from before the key not kept' $e/edits_s1_refused_delete.scm host $rt 'b && b.v === v ? [b.s, b.e, b.d] :' 'false ? [b.s, b.e, b.d] :'
	served_mutant 'S2: the selection direction lost' $e/edits_s7_refused_delete_focused_end_of_selection_kept.scm host $rt '[b.s, b.e, b.d] :' "[b.s, b.e, 'none'] :"
	served_mutant 'S3: the selection not read at compositionstart' $e/edits_s8_refused_commit_over_a_selection.scm host $rt $'      composing.add(e.target);\n      noteEdit(e.target);' '      composing.add(e.target);'
	served_mutant 'S4: the caret at the end after a transform' $e/edits_c6_caret_transformed_shorter.scm host $rt 'Array(2).fill(v.length - (cur.length - sel[1]))' 'Array(2).fill(v.length)'
	served_mutant 'S5: a caret inside a surrogate pair' $e/edits_c7_caret_transformed_inside_a_character.scm host $rt '/[\uD800-\uDBFF]/.test(v[i - 1]) ? i - 1 : i' '/[\uD800-\uDBFF]/.test(v[i - 1]) ? i : i'
	served_mutant 'I1: the preedit reaches the input handlers' $e/edits_i10_delivered_once.scm expect-text $rt "if (e.type === 'input' && (e.isComposing || composing.has(t) ||" "if (e.type === 'input' && ("
	served_mutant 'I1: a write while composing shown' $e/edits_i4_write_while_composing_commit.scm expect-value $rt "!(name === 'value' && (n === answering || composing.has(n)))" "!(name === 'value' && n === answering)"
	served_mutant 'I2: the commit not delivered' $e/edits_i1_refused_commit.scm expect-value $rt $'        deliver(f);\n        edits.delete(f);' '        edits.delete(f);'
	served_mutant 'I3: the held write not shown at a cancel' $e/edits_i3_write_while_composing_canceled.scm expect-value $rt '        else showHeld(f);' ''
	# KE1: i3, i4, i5, i7 and i9 get their write from a task during the composition (a key event of a composition reaches no handler).
	# i7: its task writes the text the model has, so no value op reaches the field; the mutant writes
	# the model's value into a composing field at each update.
	served_mutant 'I1: a same-text write that touches a composing field (i7)' $e/edits_i7_write_of_the_same_text_while_composing.scm expect-value $rt '      if (mode !== SCAN) syncSelects();' '      if (mode !== SCAN) { syncSelects(); for (const f of composing) if (f[MODEL]?.value !== undefined) f.value = f[MODEL].value; }'
	served_mutant 'I1: a write while composing shown (i3)' $e/edits_i3_write_while_composing_canceled.scm expect-value $rt "!(name === 'value' && (n === answering || composing.has(n)))" "!(name === 'value' && n === answering)"
	served_mutant 'I1: a write while composing shown (i5)' $e/edits_i5_write_while_composing_refused_commit.scm expect-value $rt "!(name === 'value' && (n === answering || composing.has(n)))" "!(name === 'value' && n === answering)"
	served_mutant 'I5: the refused commit not written back' $e/edits_i5_write_while_composing_refused_commit.scm expect-value $rt '    if (own) showModel(field);' ''
	served_mutant 'I9: the deletion of a canceled composition not delivered' $e/edits_i9_write_while_composing_canceled_over_a_selection.scm expect-value $rt 'if (start && f.value !== start.v) deliver(f);' 'if (false) deliver(f);'
	served_mutant 'C2: the checkbox not written back' $e/edits_k2_refused_change_never_checked.scm expect-checked $rt 'else if (f.checked !== m.checked) f.checked = m.checked;' ''
	served_mutant 'B1: a false hole not recorded' $e/edits_k2_refused_change_never_checked.scm expect-checked $rt '          (n[MODEL] ??= {})[name] = on;' '          if (on) (n[MODEL] ??= {})[name] = on;'
	served_mutant 'R2: the radios the model has not are left checked' $e/radio_checked.scm expect-checked $rt '        for (const r of group) if (!r[MODEL].checked) r.checked = false;' ''
	served_mutant 'R2: the group is every radio' $e/edits_r4_other_group_kept.scm expect-checked $rt 'r.name === f.name && r.form === f.form &&' ''
	served_mutant 'B1: the details toggle not canceled' $e/edits_b1_details_refused.scm expect-no-attr $rt '    if (own && field !== t) e.preventDefault();' ''
	served_mutant 'B1: the details toggle canceled only while closed' $e/edits_b2_details_accepted.scm expect-no-attr $rt '    if (own && field !== t) e.preventDefault();' '    if (own && field !== t && !field.open) e.preventDefault();'
	served_mutant 'L1: the select not synced' $e/select_each.scm expect-value $rt '      if (s.selectedIndex !== k) s.selectedIndex = k;' ''
	served_mutant 'L1: added options not synced' $e/select_each.scm expect-value $rt '    if (before !== NONE) optionsIn(parentOf(nodes[before]));' ''
	served_mutant 'L1: no match selects the first option' $e/select_each.scm expect-value $rt '      let k = -1;' '      let k = 0;'
	served_mutant 'L2: a refused pick not shown' $e/select_each.scm expect-value $rt $'      picks.add(f);\n      syncSelects();' ''
	served_mutant 'SSR1: the textarea default value not written' $e/edits_a4_refused_textarea.scm expect-law $rt '              if (n.defaultValue !== s) n.defaultValue = s;' ''
	# SSR4 since JF3: the server text that goes is a repair, which a matching page has none of.
	served_mutant 'SSR4: the textarea server text not adopted' examples/hydrate_repair_l3/specs/hydr_clean.scm host $rt "if (nameOf(cur) !== 'textarea' && !hasAttr(cur, STATIC)) while (c)" 'if (!hasAttr(cur, STATIC)) while (c)'
	# JF3, HY1, RD1b: hydration's rules in runtime.js (docs/BOINK_CONSOLIDATE.md), one mutant each,
	# on examples/hydrate_repair_l3/specs. M2 a foreign node stays; M1/M3 the static id is no key;
	# M5 the root is never rebuilt; M7 no repair line; M9 the markers not read, without their
	# stack, and an error at a broken one; A1 the static attributes not written; A2 no sweep; J0
	# dirtiness against the empty value (as after the sweep); J1 the user's state not kept through
	# the first update; J2 nothing delivered, and `change` to the focused field; J5 every radio
	# delivered; J6 the repaired regions ignored; J7 the reverse order.
	hr=examples/hydrate_repair_l3/specs
	served_mutant 'M2: a foreign node stays' $hr/hydr_foreign_element.scm expect-absent $rt $'    repair(hy, 0, n);\n    removeNode(n);' '    repair(hy, 0, n);'
	served_mutant 'M3: the static id is no key of the match' $hr/hydr_other_id.scm host $rt "(!hasAttr(tn, 'id') || getAttr(n, 'id') === getAttr(tn, 'id'))" 'true'
	served_mutant 'M5: the root is never rebuilt' $hr/hydr_root.scm host $rt '      ok = hy.elements > 0;' '      ok = true;'
	served_mutant 'M7: no repair line' $hr/hydr_extra_row.scm host $rt 'if (check) globalThis.boinkRepair?.(kind, n, root, hy.at.at(-1));' 'if (false) globalThis.boinkRepair?.(kind, n, root, hy.at.at(-1));'
	served_mutant 'M9: the markers not read' $hr/hydr_clean.scm expect-hydrated $rt 'if (MARKED[k[j + 1]]) kinds.set(' 'if (false) kinds.set('
	served_mutant 'M9: the markers without their stack' $hr/hydr_marker_nested.scm expect-same-node $rt "        if (d[0] !== '/') depth++;" ''
	served_mutant 'M9: an await region not marked' examples/hydrate_await_l3/specs/hydr_await_shift.scm host $rt "5: 'each', 7: 'each', 17: 'await' };" "5: 'each', 7: 'each' };"
	served_mutant 'M9: a broken marker is an error' $hr/hydr_marker_broken.scm host $rt '    // A missing, broken or unpaired marker: the region is made again (M9), and J6 holds in it.' "    throw new Error('broken marker');"
	served_mutant 'A1: the static attributes not written' $hr/hydr_attr_view.scm expect-attr $rt '          if (getAttr(el, a.name) !== a.value) a.name' '          if (false) a.name'
	served_mutant 'A2: no sweep' $hr/hydr_attr_extra.scm expect-no-attr $rt 'if (!given.has(a.name) && swept(a.name, nameOf(el))) dropAttr(el, a.name);' ';'
	served_mutant 'J0: dirty against the empty value' $hr/hydr_clean_swept.scm expect-text $rt "f.type !== 'file' && f.value !== f.defaultValue;" "f.type !== 'file' && f.value !== '';"
	served_mutant 'J1: the state not kept through the first update' $hr/hydr_dirty_text.scm expect-value $rt '    if (mode === ADOPTED) restoreHeld();' ''
	served_mutant 'J2: nothing delivered' $hr/hydr_dirty_text.scm expect-text $rt '  if (held && !life.dead) deliverHeld();' ''
	served_mutant 'J2: change to the focused field' $hr/hydr_dirty_text_focused.scm expect-text $rt " && !(type === 'change' && text && focused)" ''
	served_mutant 'J5: every radio delivered' $hr/hydr_dirty_radio.scm expect-text $rt "      if (f.type === 'radio' && !f.checked) continue;" ''
	served_mutant 'J6: the repaired regions ignored' $hr/hydr_dirty_shifted.scm expect-text $rt '        if (regions.some((g) => g.repaired)) reset(f);' '        if (false) reset(f);'
	served_mutant 'J7: the reverse order' $hr/hydr_dirty_two.scm expect-text $rt '    for (const { f, focused } of kept) {' '    for (const { f, focused } of kept.reverse()) {'
	# HT1: a template's children are in its content: the adopted template's descent, the rebuilt
	# template's children, and the content's place in a repair line (check-repairs.js).
	served_mutant 'HT1: the adopted template walked as its child nodes' $hr/hydr_template.scm expect-hydrated $rt '      const into = contentOf(cur);' '      const into = cur;'
	served_mutant 'HT1: the rebuilt template built as its child nodes' $hr/hydr_template_rebuilt.scm expect-count $rt 'contentOf(el), null, null, hy, true' 'el, null, null, hy, true'
	# RD1c: a missing element is created when the server's element there is a later sibling's.
	served_mutant 'RD1c: a missing element rebuilt from the next one' examples/hydrate_l3/specs/hydrate_mangle.scm host $rt ' || later(tn, cur) ? null : cur;' ' ? null : cur;'
	served_mutant 'HT1: no path through a template content' $hr/hydr_template_repair.scm host platforms/web/www/check-repairs.js 'c = kindOf.call(p) === 11 ? hostOf(p, root) : p;' 'c = p;'
	# D14: the place in a repair line (check-repairs.js): the 4th argument not used.
	served_mutant 'D14: the repair line has no place' $hr/hydr_place_lines.scm host platforms/web/www/check-repairs.js "\${place ? \` in {@render} at \${place}\` : ''}" ''
	# D14, RV5 (docs/RENDER_VALUE_DESIGN.md 14, H1 and H5): the place of a value on `hy.at`, on a page whose
	# view built from data breaks the content model (examples/hydrate_place). No export of the places
	# (no suffix); the host's list with no place; `hy.at` not popped (the repair after the value gets its
	# place); the place pushed on `hy.stack` as well (J6: a field the user filled in the value is reset);
	# the value's blocks adopted as new nodes (every node is a repair, examples/hydrate_value).
	vp=examples/hydrate_place/specs/hydr_place.scm
	served_mutant 'D14: the places are not read' $vp host $rt 'if (check && x.anchor_places) {' 'if (false && x.anchor_places) {'
	served_mutant 'D14: the host lists no place' $vp host platforms/web/host/host.zig '    E.anchorPlaces(&PLACES);' ''
	served_mutant 'D14: hy.at is not popped' $vp host $rt '      if (place) hy.at.pop();' ''
	served_mutant 'D14: the place is pushed on hy.stack' $vp expect-value $rt $'      if (place) hy.at.push(place);\n      for (const c of list) cur = adoptBlock(c, parent, cur, end, hy, make);\n      if (place) hy.at.pop();' $'      if (place) { hy.at.push(place); hy.stack.push({ repaired: false }); }\n      for (const c of list) cur = adoptBlock(c, parent, cur, end, hy, make);\n      if (place) { hy.at.pop(); hy.stack.pop(); }'
	served_mutant 'PV7: a view built from data is mounted new at hydration' examples/hydrate_value/specs/hydr_value_clean.scm expect-hydrated $rt '      for (const c of list) cur = adoptBlock(c, parent, cur, end, hy, make);' '      for (const c of list) cur = adoptBlock(c, parent, cur, end, hy, !!place || make);'
	# D8, PV5: `View.stateless` keeps a handler as a valid attribute name (no "refused" line).
	served_mutant 'D8: a handler of a view built from data is a valid name' examples/hydrate_value/specs/hydr_value_stateless.scm host packages/core/View.roc 'On(e, _, _) => Static("on${e} left out: {@render} has no state", "")' 'On(e, _, _) => Static("on${e}", "")'
	# The boot hold put in runtime.js (the release flavor): scripts/hold-check.sh fails on it.
	if [ $build = 0 ] && pick; then
		mkdir -p "$work/hold-mutant"
		python3 -I - "$rt" "$work/hold-mutant/runtime.js" <<-'PY' || exit 1
			import sys
			src, dst = sys.argv[1:]
			old = "  const bytes = typeof wasm === 'string'"
			s = open(src).read()
			assert s.count(old) == 1, "the mutant does not apply (" + src + " changed): " + old
			open(dst, "w").write(s.replace(old, "  await window.boinkHold;\n" + old))
		PY
		if scripts/hold-check.sh "$work/hold-mutant/runtime.js" 2>/dev/null; then
			echo "spec-web: the mutant (the boot hold in runtime.js) was not killed" >&2
			exit 1
		fi
		echo "spec-web: mutant (the boot hold in runtime.js) killed: scripts/hold-check.sh"
	fi
	# A host call's reply that writes nothing (JF1 once shadowed `answer` with its write-back, so
	# every task reply failed): search.scm's hits never come.
	served_mutant 'a host call reply writes nothing' examples/search_l3/specs/search.scm until $rt "  function answer(out, status, text = '', num = 0, body = new Uint8Array()) {" "  function answer(out, status, text = '', num = 0, body = new Uint8Array()) {
    if (out !== null) return undefined;"
	# KT6: the restarts after a trap (runtime.js `restartable`). No restart: the page keeps the
	# trapped instance's count (restart.scm). No limit: onFatal never comes (restart_limit.scm).
	# A trap in a restart's mount not counted: the restarts loop, bounded here at 200 mounts so
	# the mutant ends (restart_mount.scm). A call into the ended instance (its late reply) not
	# dropped: the reply of a task's request (`ioWait`) updates and checks its view against the new instance's page (restart_late.scm).
	served_mutant 'a trap does not restart' tests/spec/specs/restart.scm expect-text platforms/web/www/runtime.js '      run({ ...options, hydrate: false });' ''
	served_mutant 'the restarts have no limit' tests/spec/specs/restart_limit.scm host platforms/web/www/runtime.js 'if (app.restarts >= limit) {' 'if (false) {'
	served_mutant 'a trap in the mount of a restart is not counted' tests/spec/specs/restart_mount.scm until platforms/web/www/runtime.js '      app.restarts++;' '      if (life.up) app.restarts++; else if ((globalThis.spins = (globalThis.spins ?? 0) + 1) > 200) return;'
	served_mutant 'a late reply reaches the ended instance' tests/spec/specs/restart_late.scm expect-no-task-errors platforms/web/www/runtime.js $'    if (life.dead) return never();\n    if (k !== 63 && (canceled' '    if (k !== 63 && (canceled'
	# RD1a: an app with tasks does not start without JSPI (runtime.js `restartable`). No
	# refusal: the tasks app starts and onFatal is never called (nojspi_tasks.scm). A refusal for
	# every app: the counter does not start (nojspi_plain.scm). onFatal not called: the refused page
	# never ends its open (nojspi_tasks.scm).
	served_mutant 'no refusal without JSPI' tests/spec/specs/nojspi_tasks.scm host platforms/web/www/runtime.js "if (!JSPI && WebAssembly.Module.imports(module).some((i) => i.name === 'js_wait')) {" 'if (false) {'
	served_mutant 'a refusal without JSPI for every app' tests/spec/specs/nojspi_plain.scm expect-text platforms/web/www/runtime.js "if (!JSPI && WebAssembly.Module.imports(module).some((i) => i.name === 'js_wait')) {" 'if (!JSPI) {'
	served_mutant 'the refusal does not call onFatal' tests/spec/specs/nojspi_tasks.scm 'error:the app did not mount' platforms/web/www/runtime.js '    options.onFatal?.(e);' ''
	# F1: kind 1 of the web host drops every `boink-` header (a directive, never sent); /upload answers 400 to one.
	served_mutant 'a boink- header that goes to the server' examples/upload_l3/specs/upload.scm until platforms/web/www/runtime.js '          else if (v.length) headers.push' '          if (v.length) headers.push'
	# ST4: storage kinds 74 to 76 and the `storage` subscription of runtime.js (stored_msgpack.scm and
	# persist.scm): bytes (75) not written, bytes (74) read as text, a clear (76) that removes nothing,
	# a subscription that listens to no event, and one that takes every key (a reread of `bad` is seen).
	sm=tests/spec/specs/stored_msgpack.scm
	served_mutant 'bytes (75) are not stored' $sm expect-storage platforms/web/www/runtime.js 'else if (k === 75) s[key] = btoa(' 'else if (k === 75) btoa('
	served_mutant 'bytes (74) are read as text' $sm expect-text platforms/web/www/runtime.js "k < 71 ? [200, v] : [200, '', Uint8Array.from(atob(v), (c) => c.charCodeAt(0))]" '[200, v]'
	served_mutant 'a clear (76) removes nothing' $sm expect-no-storage platforms/web/www/runtime.js 'if (k === 76) keys.forEach((n) => delete s[n]);' 'if (k === 76) 0;'
	served_mutant 'the storage subscription listens to no event' tests/spec/specs/persist.scm expect-text platforms/web/www/runtime.js "        addEventListener('storage', f);" ''
	served_mutant 'the storage subscription takes every key' tests/spec/specs/persist.scm expect-text platforms/web/www/runtime.js '(!e.key || e.key === storagePrefix + arg.slice(2))' 'true'
	# STBLK: a blocked browser storage (blocked_storage.scm): the area read before `try` stops the
	# mount; a `storage` handler that reads both areas loses the events of the free one.
	served_mutant 'a blocked area is read outside try' tests/spec/specs/blocked_storage.scm 'error:the app did not mount' platforms/web/www/runtime.js $'    const key = storagePrefix + text;\n    try {' $'    const key = storagePrefix + text;\n    if (num ? sessionStorage : localStorage) 0;\n    try {'
	served_mutant 'the storage handler reads both areas' tests/spec/specs/blocked_storage_session.scm expect-text platforms/web/www/runtime.js 'e.storageArea === area() &&' 'e.storageArea === [localStorage, sessionStorage][arg[0]] &&'
	# F10, the transfers of the add-on stream.js and core `collect!` (tests/spec/fetch_directives.scm,
	# last in the list so the parts of the mutants above stay as they were): an upload that
	# reports no progress, a response stream cut short after its first chunk, a `collect!` that
	# drops the first chunk, a request stream sent without fetch's `duplex`.
	served_mutant 'stream.js reports no upload progress' tests/spec/specs/fetch_directives.scm until platforms/web/www/stream.js 'x.upload.onprogress = x.upload.onload = (e) => push(' 'x.upload.onprogress = x.upload.onload = (e) => 0 && push('
	served_mutant 'stream.js cuts a stream short' tests/spec/specs/fetch_directives.scm until platforms/web/www/stream.js 'if (!got || got.done) break;' 'if (!got || got.done || n) break;'
	served_mutant 'collect! drops a chunk' tests/spec/specs/fetch_directives.scm until packages/core/Http.roc '$body = $body.concat(c)' '$body = if ($p.received == 0) $body else $body.concat(c)'
	# A web stub of chunks that gives them all with the head (test-http.js): fetch_stream.scm sees "one" too early.
	served_mutant 'a web stub of chunks ignores :every' tests/spec/specs/fetch_stream.scm expect-text platforms/web/www/test-http.js '}, (i + 1) * s.every),' '}, 0),'
	served_mutant 'stream.js sends a request stream without duplex' tests/spec/specs/fetch_directives.scm until platforms/web/www/stream.js "      opts.duplex = 'half';" ''
	# F6, examples/api_l3: api.scm (the staged answers) and api-web.scm (the dev server). A 4xx that
	# `decoded` reads as a value (the 422 shows no field errors); `percent` that keeps a space (the
	# search request has no stub); `retry_after` that retries a POST with no key, and one that
	# ignores the key; `first!` that starts a task for each call, `latest!` that cancels nothing, and
	# `Ctx.cancel!` that does nothing (a report's answer, a search's older answer); a stream whose
	# last line (no newline) is dropped at the end. (A `task` that writes its reply after a cancel is not a mutant: the host drops the write of a canceled task.)
	# Against the dev server: no upload progress, a `collect!` that drops the first chunk of the
	# answer, and a host that sends the cookie under `credentials(Omit)`.
	api=examples/api_l3/specs/api.scm apiw=examples/api_l3/specs/api-web.scm
	served_mutant 'decoded reads a 4xx as a value' $api expect-text packages/core/Http.roc 'if is_2xx(r.status) {' 'if r.status < 500 {'
	served_mutant 'percent keeps a space' $api expect-request packages/core/Http.roc "or b == '-' or b == '.'" "or b == '-' or b == ' ' or b == '.'"
	served_mutant 'retry_after retries a POST with no key' $api expect-request packages/core/Http.roc 'safe = keyed or [Get, Head, Put, Delete, Options].contains(method)' 'safe = keyed or [Get, Head, Put, Delete, Options, Post, Patch].contains(method)'
	served_mutant 'retry_after ignores the idempotency-key' $api expect-text packages/core/Http.roc 'safe = keyed or [Get' 'safe = (keyed and Bool.False) or [Get'
	served_mutant 'first! starts a task for each call' $api expect-request packages/core/Ctx.roc 'first! = |ctx, key, task!| start!(ctx, key, 1, |io| finish!(io, task!(io)))' 'first! = |ctx, _key, task!| start!(ctx, "", 0, |io| finish!(io, task!(io)))'
	served_mutant 'latest! cancels nothing' $api expect-text packages/core/Ctx.roc $'latest! = |ctx, key, task!| {\n\t\tCtx.cancel!(ctx, key)\n\t\tstart!(ctx, key, 0, |io| finish!(io, task!(io)))' $'latest! = |ctx, _key, task!| {\n\t\tstart!(ctx, "", 0, |io| finish!(io, task!(io)))'
	served_mutant 'Ctx.cancel! does nothing' $api expect-text packages/core/Ctx.roc 'cancel! = |ctx, key| say!(ctx, 1, key, "")' 'cancel! = |_ctx, _key| {}'
	served_mutant 'a stream drops its last line' $api expect-text examples/api_l3/app.roc 'last = if ($rest == "") [] else [$rest]' 'last = []'
	served_mutant 'stream.js sends no upload progress to the api example' $apiw until platforms/web/www/stream.js 'x.upload.onprogress = x.upload.onload = (e) => push(' 'x.upload.onprogress = x.upload.onload = (e) => 0 && push('
	served_mutant 'collect! drops the first chunk of the api upload answer' $apiw until packages/core/Http.roc '$body = $body.concat(c)' '$body = if ($p.received == 0) $body else $body.concat(c)'
	served_mutant 'a host that sends the cookie under Omit' $apiw until platforms/web/www/runtime.js 'headers, credentials: d.credentials, redirect' 'headers, redirect'
	# FM4, examples/form/specs/form.scm (core Form: each mutant changes one line of packages/core/Form.roc,
	# and the app is built with it): the visibility of an issue ignores `touched` (the message shows at the
	# mount); `begin` lets a second submit through (two POSTs); `check_later!` asks the server about a name
	# that has an issue of its own; `sent` ignores a 422 (the form is `failed`, no text at the field);
	# `edit` keeps what the server said about the field; `sent` ignores `since` (the 422 for the old text
	# comes back to the edited field).
	fm=examples/form/specs/form.scm
	served_mutant 'Form.issues ignores touched' $fm expect-text packages/core/Form.roc ' and f.touched.any(|t| covers(t, x.path)))' ')'
	served_mutant 'Form.begin lets a second submit through' $fm expect-request packages/core/Form.roc 'begin = |f| if (f.state == Sending) Err(Busy) else' 'begin = |f| if (f.submits > 99999) Err(Busy) else'
	served_mutant 'check_later! asks about a field with an issue of its own' $fm expect-request packages/core/Form.roc '				if own.is_empty() {' '				if own.len() < 99 {'
	served_mutant 'Form.sent ignores a 422' $fm expect-text packages/core/Form.roc 'Err(HttpErr(Status(res))) if res.status == 422 and' 'Err(HttpErr(Status(res))) if res.status == 4220 and'
	served_mutant 'Form.edit keeps what the server said' $fm expect-text packages/core/Form.roc '{ ..f, found: f.found.drop_if(|x| covers(path, x.path)), since }' '{ ..f, since }'
	served_mutant 'Form.sent ignores since' $fm expect-text packages/core/Form.roc 'fresh = keyed.drop_if(|x| f.since.any(|p| covers(p, x.path)))' 'fresh = keyed'
	# RT7, examples/routes/specs/routes.scm (rt-router.md 12): router.js that takes no link
	# click (the browser loads the page: the root layout's counter starts again) and that does not
	# undo a held Back (the location moves); core Router whose `apply` keeps the index on a pop (the
	# entry the layout shows); the modules boink generates for the app, mutated in its stage: an
	# `href` that does not encode a segment (`x?y` becomes a query), and the guard's effect keyed on
	# nothing, so it runs at the mount only (a guarded page that the app comes to later stays at its
	# URL). (A typed segment tried before a static one is roc's redundant-pattern warning, which fails
	# the build: no spec needed.)
	rs=examples/routes/specs/routes.scm rg=examples/routes/.boink/app
	served_mutant 'router.js takes no link click of the routed app' $rs expect-text platforms/web/www/router.js $'    e.preventDefault();\n    move(\'push\', to);' '    ;'
	served_mutant 'router.js does not undo a held Back' $rs expect-current-location platforms/web/www/router.js 'return void ((undo = 1), history.go(at - i));' 'return;'
	served_mutant 'Router.apply keeps the index on a pop' $rs expect-text packages/core/Router.roc '{ url: seen, at: i, entries: put(nav.entries, i, seen), held: None }' '{ url: seen, at: nav.at, entries: put(nav.entries, i, seen), held: None }'
	served_mutant 'Route.href does not encode a segment' $rs expect-current-location $rg/Route.roc 'Path(q) => at(q.path.map(Router.encode_segment))' 'Path(q) => at(q.path)'
	served_mutant 'the guard effect is keyed on nothing' $rs expect-current-location $rg/Routes.roc '		Redirect(r) => Route.href(r)' '		Redirect(_) => ""'
	# R1: a record through `<boink:persist>` (persist_record.scm): the mount read of View.persist drops what the codec decoded.
	served_mutant 'a persist whose mount read drops the stored value' tests/spec/specs/persist_record.scm expect-text packages/core/View.roc $'Ok(v) => lens.modify(m2, |_| v)\n\t\t\t\t\t\t\t\t\t\t\t\t\t\tErr(Missing) => m2' $'Ok(_) => m2\n\t\t\t\t\t\t\t\t\t\t\t\t\t\tErr(Missing) => m2'
	# MPOLD: a record that 0.0.7 stored with its declared field count (persist_old.scm): Codec.msgpack reads with the strict MsgPack.parse only (no 0.0.7 form).
	served_mutant 'Codec.msgpack without the 0.0.7 read' tests/spec/specs/persist_old.scm expect-text packages/core/Codec.roc 'MsgPack.parse_declared_count(raw).map_err(' 'MsgPack.parse(raw).map_err('
	# ST10, `io.exclusive!` (exclusive.scm, exclusive_hold.scm, exclusive_web.scm; the web host is locks.js): a section whose
	# body fails keeps its hold (the release, kind 79, is not sent on an `Err` path: the take of the
	# same name in that task then fails as a nested take); a hold that outlives its task (the add-on does
	# not give it to the task's scope: a canceled holder never frees the lock for the waiter); a lock
	# named without the app's prefix (two apps of one origin would share it).
	served_mutant 'the release (79) is not sent on an Err path' tests/spec/specs/exclusive.scm expect-text packages/core/Io.roc $'\t\t\tresult = body!(io)\n\t\t\t_ = (io.call!)(79, r.num, "", [])\n\t\t\tvalue = result?\n' $'\t\t\tresult = body!(io)\n\t\t\tvalue = result?\n\t\t\t_ = (io.call!)(79, r.num, "", [])\n'
	served_mutant 'a hold outlives its task' tests/spec/specs/exclusive_hold.scm expect-text platforms/web/www/locks.js 'task?.scopes.at(-1)?.conns.push(hold.free);' ''
	served_mutant 'a lock named without the app prefix' tests/spec/specs/exclusive_web.scm host platforms/web/www/locks.js 'navigator.locks.request(prefix + name,' 'navigator.locks.request(name,'
	# WN3 (docs/GUIDE.md "Lazy lists", .tmp/design/v005/wn.md 15.2), the web host of the lazy each. M1: the slice that the
	# host asks for has one place too few (the design's M1, a place missing in the middle, is this
	# one: the law of the places cannot see a hole that the host makes with a whole range); M2: a range move
	# plays the transitions of the rows; M3: the focus pin is never sent; M4: one stripe filler too few;
	# M5: the range event of values that did not change; M7: the header's length one too small; M8: the place
	# of a key one too far (the design's M8, the source index for the place in a kept list, is this
	# kind: the place that `scroll_to!` gets from the engine); M9: the hydration that does not know a lazy region.
	# M6 (the native runner) and M10 (the release strings) is scripts/lazy-release-check.mjs, a part of test-node.
	served_mutant 'WN3 M1: the host asks for one place too few' tests/spec/specs/lazy_basic.scm expect-count platforms/web/www/runtime.js 'ask(s, start, end, a);' 'ask(s, start, end > start + 2 ? end - 1 : end, a);'
	served_mutant 'WN3 M2: a range move with no WINDOW_MOVE' tests/parity/specs/lazy_local.scm expect-count hostlib/engine/engine.zig $'            WRITE = .shape;\n            WINDOW_MOVE = true;\n            RANGE_MOVE = true;' $'            WRITE = .shape;\n            RANGE_MOVE = true;'
	served_mutant 'WN3 M3: the focus pin is never sent' tests/spec/specs/lazy_basic.scm expect-count platforms/web/www/runtime.js 'if (guarded(() => x.lazy_pin(...two(s.bh), s.si, k))) apply();' ''
	served_mutant 'WN3 M4: one stripe filler too few' tests/spec/specs/lazy_stripe.scm expect-css platforms/web/www/runtime.js 'const want = s.stripe > 1 ? (((s.c0 + place - 1 - c) % s.stripe) + s.stripe) % s.stripe : 0;' 'const want = Math.max(0, (s.stripe > 1 ? (((s.c0 + place - 1 - c) % s.stripe) + s.stripe) % s.stripe : 0) - 1);'
	served_mutant 'WN3 M5: a range event for values that did not change' tests/spec/specs/lazy_basic.scm expect-text platforms/web/www/runtime.js 'if (data === s.sent) return;' ''
	served_mutant 'WN3 M7: the length of the header one too small' tests/spec/specs/lazy_basic.scm expect-range packages/core/Lift.roc '"${p.len.to_str()} ${n(a)} ${n(z)} ${n(pk)} ${a ?? ""} ${z ?? ""} ${pk ?? ""}"' '"${p.len.minus_saturated(1).to_str()} ${n(a)} ${n(z)} ${n(pk)} ${a ?? ""} ${z ?? ""} ${pk ?? ""}"'
	served_mutant 'WN3 M8: the place of a key one too far' tests/spec/specs/lazy_basic.scm expect-range hostlib/engine/engine.zig 'if (std.mem.eql(u8, splitKey(slice(k), &idx), key)) return @intCast(n);' 'if (std.mem.eql(u8, splitKey(slice(k), &idx), key)) return @intCast(n + 1);'
	served_mutant 'WN3 M9: hydration that does not know a lazy region' examples/hydrate_lazy_l3/specs/hydrate_lazy.scm expect-hydrated platforms/web/www/runtime.js "5: 'each', 7: 'each', 17: 'await'" "5: 'each', 17: 'await'"
	# The frame counters of the check host (R5).
	fs=tests/spec/specs/frame_stats.scm
	served_mutant 'frame counters without the allocations' $fs host platforms/web/host/host.zig 'STATS.done(lib.alloc.ROC_ALLOCS - allocs,' 'STATS.done(lib.alloc.ROC_ALLOCS - allocs - 1,'
	served_mutant 'no FrameStats report on the web' $fs host platforms/web/host/host.zig 'if (STATS.report()) |rec| events = appended(events, &rec);' ''
	served_mutant 'the capture check tells the command list of the host' $fs expect-law platforms/web/host/host.zig 'const held: usize = if (p == @intFromPtr(GAME_CMDS.elements_ptr)) 1 else 0;' 'const held: usize = 0;'
	served_mutant 'the 60th turn does not look for a capture' tests/spec/specs/frame_share.scm expect-promise hostlib/engine/engine.zig $'            DEPS = compile.ALL;\n            H.checked();' $'            DEPS = compile.ALL;'
	served_mutant 'each turn of the frame loop walks the whole model' tests/spec/specs/frame_share.scm expect-law platforms/web/host/host.zig 'dbgCapture(false);' 'dbgCapture(true);'
	served_mutant 'a number of the model is taken for a pointer' tests/spec/specs/number_address.scm expect-law platforms/web/host/host.zig 'or lib.alloc.isDataStart(c, p)' 'or true'
	served_mutant 'a turn does not see a new holder' tests/spec/specs/frame_share_now.scm expect-promise platforms/web/host/host.zig 'dbgCapture(false);' ''
	served_mutant 'a capture of a turn waits for the next refresh' tests/spec/specs/frame_share_now.scm expect-promise platforms/web/host/host.zig '@intFromBool(drew or told)' '@intFromBool(drew or (told and drew))'
	served_mutant 'FrameStats decodes a moved list as kept' $fs expect-text packages/core/Frame.roc 'commands_moved: word(record, 8) != 0' 'commands_moved: word(record, 8) == 2'
	# The state lists, the counters of a turn and of a service step (perf-010 T4 to T6): a step
	# that keeps a second holder of its list copies it at each turn or message.
	served_mutant 'a step that holds its list twice from the start' tests/spec/specs/frame_state.scm host tests/spec/frame_state/State.roc 'hold: Bool.False, list: Encoder.new({})' 'hold: Bool.True, list: Encoder.new({})'
	served_mutant 'a steady service that holds its list twice' tests/spec/specs/service_steady.scm host tests/spec/service_steady/Steady.roc 'Worker.service("steady", start, step_of(Bool.False))' 'Worker.service("steady", start, step_of(Bool.True))'
	served_mutant 'the service counters without the Roc bytes' tests/spec/specs/service_steady.scm host platforms/web/www/jobs.js 'stats.abytes = Math.max(stats.abytes, data.abytes);' 'stats.abytes = 0;'
	# The labeled refresh of the frame loop (R4).
	fw=tests/spec/specs/frame_write.scm
	served_mutant 'a labeled refresh at every turn' $fw expect-text hostlib/engine/engine.zig 'if (!at_once and now_ns -| at < every_ns) return false;' 'if (!at_once and now_ns -| at < every_ns / 1000) return false;'
	served_mutant 'an Idle turn waits for the rate' $fw expect-text hostlib/engine/engine.zig 'if (!at_once and now_ns -| at < every_ns) return false;' 'if (!(at_once and every_ns == 0) and now_ns -| at < every_ns) return false;'
	served_mutant 'a handler refresh leaves the frames pending' $fw expect-text hostlib/engine/engine.zig 'if (DEBUG and CHECK and FRAME_PENDING != 0) {' 'if (false) {'
	served_mutant 'a bit wakes the label beside it' $fw until hostlib/engine/engine.zig 'ids[n] = FRAME_IDS[@ctz(x)];' 'ids[n] = FRAME_IDS[@ctz(x) ^ 1];'
	served_mutant 'the ops of a labeled refresh are not applied' $fw until platforms/web/www/game.js 'if (drew) apply();' ''
	served_mutant 'a labeled refresh is not counted' $fw host platforms/web/host/host.zig 'if (counted and drew) STATS.refreshed();' ''
	served_mutant 'the law is checked while the view is behind' tests/spec/specs/frame_write_scroll.scm expect-law platforms/web/host/host.zig 'if (DEBUG and E.framePending()) return 0;' ''
	served_mutant 'no stale check in a turn with nothing pending' tests/spec/specs/frame_write_silent.scm until hostlib/engine/engine.zig 'if (FRAME_PENDING == 0) return frameCheck();' 'if (FRAME_PENDING == 0) return false;'
fi

# --build: the apps of the list (the specs' apps, then those of the mutants' specs), the hydrate
# app with its static render and the web runner, BUILDS at a time (one roc build each: most of
# the job), each with its log in the build's out/; then the stamp, last, so a build that did not
# finish has none.
if [ $build = 1 ]; then
	# one NAME CMD...: CMD in the background, at most BUILDS at a time (wait -n: the next one ends);
	# out/NAME.ok when it passed.
	running=0
	one() {
		local name=$1
		shift
		[ $running -lt "$builds" ] || { wait -n; running=$((running - 1)); }
		{ "$@" >"$work/out/$name.build" 2>&1 && : >"$work/out/$name.ok"; } &
		running=$((running + 1))
	}
	names=(runner hydrate_l3 hydrate_fields_l3 hydrate_repair_l3 hydrate_await_l3 hydrate_lazy_l3 hydrate_value hydrate_place hydrate_deep rec loads_hydrate)
	one runner web_build tests/spec "$work/web"
	# The served apps with their static render: examples/hydrate_l3, examples/hydrate_fields_l3 (the
	# server render of a textarea and a select, JF1), examples/hydrate_repair_l3 and
	# examples/hydrate_await_l3 (JF3), examples/hydrate_value, examples/hydrate_place and examples/hydrate_deep (a view
	# built from data, RV5).
	for a in hydrate_l3 hydrate_fields_l3 hydrate_repair_l3 hydrate_await_l3 hydrate_lazy_l3 hydrate_value hydrate_place hydrate_deep; do
		one $a sh -c 'scripts/roc-build-app.sh "$1" "$2" "examples/$4/app.roc" "$3/$4.wasm" && timeout 60 node scripts/prerender.mjs "$3/$4.wasm" "$3/$4.html"' $a "$roc" "$opt" "$site/build/$opt" $a
	done
	# tests/spec/rec_tree (STATEFUL_RECURSION_DESIGN H1, H2): one wasm, served as rec_tree and, with
	# the flags "80" in its static render, as rec_cap.
	one rec sh -c 'scripts/roc-build-app.sh "$1" "$2" tests/spec/rec_tree/app.roc "$3/rec_tree.wasm" && cp "$3/rec_tree.wasm" "$3/rec_cap.wasm" && timeout 60 node scripts/prerender.mjs "$3/rec_tree.wasm" "$3/rec_tree.html" && timeout 60 node scripts/prerender.mjs "$3/rec_cap.wasm" "$3/rec_cap.html" 80' rec "$roc" "$opt" "$site/build/$opt"
	# tests/spec/loads_hydrate (LOAD_DESIGN 7): a load whose entry `init!` sets, in the static render.
	one loads_hydrate sh -c 'scripts/roc-build-app.sh "$1" "$2" tests/spec/loads_hydrate/app.roc "$3/loads_hydrate.wasm" && timeout 60 node scripts/prerender.mjs "$3/loads_hydrate.wasm" "$3/loads_hydrate.html"' loads_hydrate "$roc" "$opt" "$site/build/$opt"
	for i in "${!build_srcs[@]}"; do
		src=${build_srcs[i]} out=${build_outs[i]}
		names+=("app-${src//\//_}")
		mkdir -p "$(dirname "$out")"
		one "app-${src//\//_}" scripts/roc-build-app.sh "$roc" "$opt" "$src" "$out"
	done
	wait
	bad=0
	for f in "${names[@]}"; do
		[ -f "$work/out/$f.ok" ] && continue
		cat "$work/out/$f.build" >&2
		echo "spec-web: $f did not build (log .tmp/spec-web-build/out/$f.build)" >&2
		bad=1
	done
	[ $bad = 0 ] || { echo "spec-web: the build FAILED ($SECONDS s)" >&2; exit 1; }
	# The apps on the site, `NAME SOURCE` each (need_app).
	for i in "${!build_srcs[@]}"; do
		out=${build_outs[i]}
		[ "${out#"$site"/}" = "$out" ] || echo "$(basename "$out" .wasm) ${build_srcs[i]}"
	done >"$work/apps"
	printf '%s\n' "$built_from" >"$work/stamp"
	echo "spec-web: built ${#build_srcs[@]} apps, hydrate and the web runner into .tmp/spec-web-build ($SECONDS s)"
	exit 0
fi
[ $mutant = 1 ] && echo "spec-web: $ran of the $taken mutants run${part:+ (part $part)}, each killed"
echo "spec-web: ok ($SECONDS s)"
