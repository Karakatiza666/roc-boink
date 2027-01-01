#!/usr/bin/env bash
# The gates of the Blitz and DVUI spec drivers (docs/BOINK_SPECS.md 6.2, step SP3; the DVUI
# walk, runner dvui-walk: 6.4, SP3c): every
# spec (examples/*/specs/*.scm, examples/dvui/*/specs/*.scm, tests/spec/specs/*.scm, tests/dvui/specs/*.scm,
# tests/dvui/scripts/*.scm, tests/dvui/sched/*.scm, tests/blitz/*/*.scm and
# tests/parity/specs/*.scm) goes through
# tests/spec/emit.roc (`--host HOST --driver`: the canonical step lines, or the runner's verdict lines when it runs
# nothing), each spec's app of the runner's vocabulary is built on the spec host and runs the
# lines (`--boink-spec`), and the verdict lines must equal the spec's golden (DIR/NAME.verdict,
# or DIR/NAME.HOST.verdict while HOST refuses the spec), the golden of the native and web
# runners: scripts/spec-verdict.sh compares up to each line's ` # ` (BOINK_SPECS 3.4).
# Then mutants must fail the compare: the counter's app without its +1, the timers app with
# a timer of 5 s (`kill_mutant`); on the walk also the walk spec's app with its key handler
# logging another key (tests/dvui/specs/walk.scm) and the four pointer mutants of the walk host
# (EV8, BOINK_SPEC_MUTANT: pointer.zig); on the Blitz host also one app mutant for each
# family of the typed parity checks (BOINK_SPECS 6.5), each killed at its typed check, and the
# store's host mutants (ST1c: the spec's app on the spec host with BOINK_SPEC_MUTANT), and the
# Blitz prototypes parsed by html5ever again (XS1d, BOINK_SPEC_MUTANT=parser-protos: the
# misplaced-markup spec ends in the fatal error of a ref that names no node). On every
# driver the react app with one more hole call per refresh, killed by its record
# (tests/spec/specs/react.react through scripts/react.sh check; BOINK_SPECS 17.5).
# After the specs, scripts/react.sh check holds the `expect-react` counts of the specs this run
# ran to their records (DIR/NAME.react; BOINK_SPECS 17.5); BLESS=1 does not write them
# (scripts/react.sh update does).
#
# The specs of tests/dvui/specs/ run on the Blitz and DVUI drivers only, those of
# tests/blitz/specs/ on the Blitz host (the native and web gates do not take them), those of
# tests/parity/specs/ on the web and Blitz runners (their `(hosts web blitz)`: the DVUI
# drivers skip them; SP4a), those of tests/dvui/scripts/ (the DVUI app scripts, SP4b) on the
# DVUI drivers (`(hosts dvui dvui-walk)` or `(hosts dvui-walk)`: the Blitz host skips them), those
# of tests/blitz/DIR/ (the Blitz harness suites, SP4c, `(hosts blitz)`) on the Blitz host,
# their apps on the Blitz platform (`--replace-dep` of platforms/blitz/main.roc with the spec
# host's spec.roc; a web app in place of platforms/web/main.roc, a .boink directory built by boink).
# The task specs of tests/dvui/sched (SP4e, `(hosts blitz dvui)`: one spec per app, its
# Blitz app beside its DVUI one) run at seeds 0 to 20 with a trace golden (`sweep`).
#
# Usage: scripts/spec-driver.sh blitz ROC ZIG [--no-mutant [K/N] | --mutants [K/N]]
#        scripts/spec-driver.sh dvui|dvui-walk ROC ZIG HOST [--no-mutant [K/N] | --mutants [K/N]]
# --no-mutant runs the specs only; --mutants runs the mutants only (on the step lines of the
# specs, no spec run). With K/N (a part), only the specs of the apps, or the mutants, whose
# number is K modulo N (numbered from 1 in their order: the apps in the order the specs below
# name them, the mutants in the order they are killed): zig build spec-blitz runs the specs,
# spec-blitz-1 to -3 the specs of every third app (`--no-mutant 1/3` to `3/3`; the specs
# alone took 466 s at load 8 to 9 after SP5b, SP5k, and one of two parts 576 s at load 14 to
# 16, SB1), spec-blitz-mutants-1 to -3 every third mutant (`--mutants 1/3` to `3/3`; with the
# specs 530 to 544 s under load after SP5a, and a half of the mutants over 600 s on a runner), so each ci step stays well under the 600 s cap of
# a job (docs/BOINK_SPECS.md 6.12). With neither flag, both (the DVUI drivers).
# blitz: the spec host comes from `scripts/blitz.sh spec-host` (cargo feature `spec`).
# dvui: HOST is the spec host object (`main_spec.zig`; zig build spec-dvui passes it);
# dvui-walk: HOST is the walk spec host library (`main_walk_spec.zig` on DVUI's testing
# backend; zig build spec-dvui-walk -Ddvui passes it). Each app is linked with it (`zig cc`).
# Each run has 60 s at most (the walk 120 s). The DVUI drivers build and run every spec at
# --opt speed and dev, the walk also with the variants of VARIANTS (below; docs/BOINK_SPECS.md
# 6.8); the Blitz host at dev, tests/blitz's specs at speed (opts_of). An app in a directory of
# .boink templates (or a routes/ tree) is built by boink, on every driver (`templated`;
# examples/dvui/*/specs are such apps). Work files:
# .tmp/spec-HOST/ (the lines and outputs of a spec under lines/DIR and out/DIR;
# .tmp/spec-HOST-KofN/ with --no-mutant K/N, .tmp/spec-HOST-mutants/ with --mutants,
# .tmp/spec-HOST-mutants-KofN/ with --mutants K/N, so the parts can run at the same time). The
# Blitz spec host is made under a lock (scripts/blitz.sh spec-host), so parts that start
# together do not build it over each other. The elapsed seconds end the output. BLESS=1 writes the goldens from this
# runner's lines, with no mutant. SPECS="A.scm ..." runs only those specs.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
host=${1:-}
usage="usage: spec-driver.sh blitz|dvui|dvui-walk ROC ZIG [HOST] [--no-mutant [K/N] | --mutants [K/N]]"
case $host in blitz | dvui | dvui-walk) ;; *) echo "$usage" >&2; exit 2 ;; esac
[ $# -ge 3 ] || { echo "$usage" >&2; exit 2; }
abs() { case $1 in /*) echo "$1" ;; */*) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) command -v "$1" ;; esac; }
roc=$(abs "$2") zig=$(abs "$3")
shift 3
host_obj=
if [ "$host" != blitz ]; then
	[ $# -ge 1 ] || { echo "spec-driver: $host needs the spec host (object or library)" >&2; exit 2; }
	host_obj=$(abs "$1")
	shift
fi
# spec-dvui-gpu (SPEC_DVUI_GPU=1): --gpu-lib=SO --wgpu-lib=SO, the GPU libraries of the spec host.
while [[ ${1:-} == --gpu-lib=* || ${1:-} == --wgpu-lib=* ]]; do
	case $1 in
		--gpu-lib=*) export BOINK_GPU_LIB=$(abs "${1#--gpu-lib=}") ;;
		*) export BOINK_WGPU_LIB=$(abs "${1#--wgpu-lib=}") ;;
	esac
	shift
done
mutant=1 only_mutants=0 part=
case ${1:-} in
	--no-mutant) mutant=0 part=${2:-} ;;
	--mutants) only_mutants=1 part=${2:-} ;;
	'') ;;
	*) echo "$usage" >&2; exit 2 ;;
esac
if [ -n "$part" ]; then
	[[ $part =~ ^[1-9][0-9]*/[1-9][0-9]*$ ]] && [ "${part%/*}" -le "${part#*/}" ] ||
		{ echo "spec-driver: $1 takes K/N with 1 <= K <= N, got '$part'" >&2; exit 2; }
fi
# in_part I: whether item I (numbered from 1) is in this run's part K/N: I is K modulo N
# (every item without a part).
in_part() { [ -z "$part" ] || [ $((($1 - 1) % ${part#*/})) = $((${part%/*} - 1)) ]; }
[ -n "${BLESS:-}" ] && mutant=0 only_mutants=0
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
# Each part its own work files (the parts of one N may run at the same time in one tree).
work=$root/.tmp/spec-$host
[ $only_mutants = 1 ] && work=$work-mutants
work=$work${part:+-${part%/*}of${part#*/}}
rm -rf "$work"
mkdir -p "$work/lines" "$work/out" "$work/bin"
specs=(examples/*/specs/*.scm examples/dvui/*/specs/*.scm tests/spec/specs/*.scm tests/dvui/specs/*.scm tests/dvui/scripts/*.scm tests/dvui/sched/*.scm tests/blitz/*/*.scm tests/parity/specs/*.scm)
# The shared GPU specs on DVUI need libboink_gpu and wgpu-native (spec-dvui-gpu -Dgpu,
# SPEC_DVUI_GPU=1): that run takes them alone, with the GPU mutants; spec-dvui leaves them out.
gpu_specs="tests/spec/specs/gpu_kinds.scm tests/spec/specs/gpu_owners.scm tests/spec/specs/gpu_surface.scm tests/spec/specs/gpu_textures.scm tests/spec/specs/gpu_frame.scm tests/spec/specs/gpu_render.scm tests/spec/specs/gpu_cube.scm tests/spec/specs/gpu_readback.scm tests/blitz/gpu_target/surface.scm tests/spec/specs/gpu_indirect.scm tests/spec/specs/gpu_atomics.scm tests/spec/specs/gpu_send_dvui.scm tests/spec/specs/gpu_pass.scm tests/spec/specs/gpu_follow.scm tests/spec/specs/gpu_ids.scm tests/spec/specs/asset_upload.scm"
dvui_gpu=0
if [ "$host" = dvui ] && [ "${SPEC_DVUI_GPU:-}" = 1 ]; then
	[ -n "${BOINK_GPU_LIB:-}" ] && [ -n "${BOINK_WGPU_LIB:-}" ] || { echo "spec-dvui: SPEC_DVUI_GPU=1 needs --gpu-lib and --wgpu-lib" >&2; exit 2; }
	read -r -a specs <<<"$gpu_specs"
	dvui_gpu=1
elif [ "$host" = dvui ]; then
	kept=()
	for s in "${specs[@]}"; do case " $gpu_specs " in *" $s "*) ;; *) kept+=("$s") ;; esac; done
	specs=("${kept[@]}")
	unset BOINK_GPU_LIB BOINK_WGPU_LIB
fi
# On DVUI only Linux has a text engine (platforms/dvui/host/text.zig): elsewhere TextRaster
# answers 3.
if [ "$host" != blitz ] && [ "$(uname -s)" != Linux ]; then
	kept=()
	for s in "${specs[@]}"; do [ "$s" = tests/dvui/specs/text_raster.scm ] || kept+=("$s"); done
	specs=("${kept[@]}")
fi
# SPECS="A.scm B.scm": only these (a quick run while working on them; no mutant).
if [ -n "${SPECS:-}" ]; then
	read -r -a specs <<<"$SPECS"
	mutant=0 only_mutants=0
fi
# --no-mutant K/N: the specs of every Nth app. The apps are numbered from 1 in the order the
# specs name them first (a spec's first `(app "PATH")` with no host word; a spec without one
# counts as an app of its own), and a part takes the specs whose app's number is K modulo N.
# So the specs of one app run in one part, which builds that app once: with every Nth spec,
# an app of many specs (the parity apps, tests/blitz/m3/forms.roc) was built in every part,
# and three parts built 112 apps where two built 95 (SB1). Not halves of the list: the
# costly ones (the tests/dvui/sched seed sweeps, the tests/blitz specs built at --opt speed)
# are in runs of one directory, one app each, so each part gets about 1/N of them. The
# number only splits the work: a spec whose app the driver takes from another form still runs
# in exactly one part.
nspecs=${#specs[@]}
if [ -n "$part" ] && [ $only_mutants = 0 ]; then
	picked=()
	declare -A app_no=()
	napps=0
	for s in "${specs[@]}"; do
		k=$(grep -o -m1 '(app "[^"]*")' "$s" | head -1)
		k=${k:-$s}
		[ -n "${app_no[$k]:-}" ] || { napps=$((napps + 1)); app_no[$k]=$napps; }
		in_part "${app_no[$k]}" && picked+=("$s")
	done
	specs=("${picked[@]}")
fi

# The step lines of every spec for this runner. Emit writes OUT/NAME.txt per spec, so each
# spec directory has its own OUT (lines/DIR with / as _): specs of one file name in two
# directories (tests/blitz/m2/counter.scm, tests/blitz/m3/counter.scm) keep their lines
# apart. key SPEC: that path of SPEC's lines and outputs without the extension.
key() { local d; d=$(dirname "$1"); echo "${d//\//_}/$(basename "$1" .scm)"; }
"$roc" build $ROC_LOWER --output="$work/emit" tests/spec/emit.roc >"$work/emit.build" 2>&1
[ -x "$work/emit" ] || { cat "$work/emit.build" >&2; echo "spec-$host: tests/spec/emit.roc did not build" >&2; exit 1; }
for d in $(for s in "${specs[@]}"; do dirname "$s"; done | sort -u); do
	group=()
	for s in "${specs[@]}"; do [ "$(dirname "$s")" = "$d" ] && group+=("$s"); done
	mkdir -p "$work/lines/${d//\//_}" "$work/out/${d//\//_}"
	"$work/emit" --host "$host" --driver --out "$work/lines/${d//\//_}" "${group[@]}" || { echo "spec-$host: emit failed" >&2; exit 1; }
done

pf= boink=
if [ "$host" != dvui-walk ] && [ -z "${BOINK_MEDIA_LIB:-}" ]; then
	# Assets, sounds and saves: the host loads libboink_media at their first use.
	"$zig" build media-libs >"$work/media.build" 2>&1 || { cat "$work/media.build" >&2; echo "spec-$host: libboink_media did not build" >&2; exit 1; }
	case $(uname -s) in Darwin) so=dylib sys=macos ;; *) so=so sys=linux ;; esac
	export BOINK_MEDIA_LIB=$root/zig-out/media/$(uname -m | sed 's/arm64/aarch64/')-$sys/libboink_media.$so
fi
if [ "$host" = blitz ]; then
	pf=$(scripts/blitz.sh spec-host) || { echo "spec-blitz: the spec host did not build" >&2; exit 1; }
	pf=./${pf#"$root"/}
	# `(host surface ...)` compares a GPU canvas with the CPU twin of the Mandelbrot kernels.
	if [ $only_mutants = 0 ] && grep -qs '(host surface ' "${specs[@]}"; then
		"$roc" build $ROC_LOWER --opt=speed --output="$work/twin" tests/mandelbrot/twin.roc >"$work/twin.build" 2>&1
		[ -x "$work/twin" ] || { cat "$work/twin.build" >&2; echo "spec-blitz: tests/mandelbrot/twin.roc did not build" >&2; exit 1; }
		export BOINK_SPEC_TWIN=$work/twin
	fi
	# The GPU specs (tests/spec/specs/gpu_*.scm) need a Vulkan driver with no window: the
	# SwiftShader ICD of the Playwright shell (as gpu-zig-test), unless one is set.
	if [ -z "${VK_ICD_FILENAMES:-}${VK_DRIVER_FILES:-}" ]; then
		for icd in tools/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-linux64/vk_swiftshader_icd.json; do
			[ -f "$icd" ] && export VK_ICD_FILENAMES=$root/$icd
		done
	fi
fi

# templated DIR SRC: SRC is built by boink: a routed app (a routes/ tree, RT3), an app with plugins
# (a Build.roc), or an app of a directory of .boink templates. On the DVUI drivers only if it imports one of them: such a
# directory may hold a hand-written DVUI app beside an html template app (tests/spec/pointer_tpl).
templated() {
	local app=$1/$2 d t name
	d=$(dirname "$app")
	[ ! -d "$d/routes" ] || return 0
	[ ! -f "$d/Build.roc" ] || return 0
	for t in "$d"/*.boink; do
		[ -e "$t" ] || continue
		[ "$host" != blitz ] || return 0
		name=$(basename "$t" .boink)
		! grep -qE "^import $name([^A-Za-z0-9_]|$)" "$app" || return 0
	done
	return 1
}

# build_app DIR SRC EXE [OPT]: SRC (a path from DIR) built on the spec host into EXE (--opt=OPT,
# default dev).
build_app() {
	local dir=$1 src=$2 exe=$3 opt=${4:-dev} log=$3.build
	rm -f "$exe" "$exe.a"
	# A template app is built by boink: plain roc does not compile the templates.
	local templates=0
	if templated "$dir" "$src"; then
		templates=1
		# Blitz: scripts/blitz.sh's choice. DVUI: BOINK (zig build's), else zig-out/bin/boink
		# (scripts/blitz.sh needs the Blitz toolchain).
		if [ -z "$boink" ]; then
			if [ "$host" = blitz ]; then
				boink=$(abs "$(scripts/blitz.sh boink-bin)")
			else
				boink=$(abs "${BOINK:-zig-out/bin/boink}")
			fi
			[ -x "$boink" ] || { echo "spec-$host: no boink (BOINK, or zig build installs it)" >&2; boink=; return 1; }
		fi
	fi
	if [ "$host" = blitz ]; then
		# An html app linked with the spec host (spec.roc's inputs): a Blitz one (tests/blitz,
		# examples/blitz; SP4c) or a web app (the parity and spec apps), by the platform its
		# header names. Both take `main : App(Model)` (FL1), which says whether the app has
		# `ops`, so a web app links spec.roc in place of the web platform. A template app is
		# built by boink, as scripts/blitz.sh build does with the plain host.
		local dep=./platforms/web/main.roc with=$pf cmd=("$roc" build $ROC_LOWER --opt="$opt")
		if grep -q 'platform "[./]*platforms/blitz/main\.roc"' "$dir/$src"; then
			dep=./platforms/blitz/main.roc
		fi
		[ $templates = 0 ] || cmd=("$boink" build --roc="$roc" --opt="$opt")
		# An app on released bundles (examples/blitz/mandelbrot): on this tree's packages too.
		local deps=(--replace-dep "$dep" "$with") source_deps source_pf words
		source_pf=$(cd "$dir" && abs "$with")
		source_deps=$("$root/scripts/source-deps.sh" "$dir/$src" "$source_pf") || return 1
		if [ -n "$source_deps" ]; then
			mapfile -t words <<<"$source_deps"
			# An app that names a released platform has no path of one to replace.
			case $source_deps in *"$source_pf"*) deps=() ;; esac
			deps+=("${words[@]}")
		fi
		(cd "$dir" && "${cmd[@]}" "${deps[@]}" --output="$exe" "$src") >"$log" 2>&1
	else
		local cmd=("$root/scripts/roc-ok.sh" "$roc" build $ROC_LOWER)
		[ $templates = 0 ] || cmd=("$boink" build --roc="$roc" --no-cache -j1)
		(cd "$dir" && "${cmd[@]}" --opt="$opt" --target="${DVUI_ROC_TARGET:-x64glibc}" --output="$exe.a" "$src") >"$log" 2>&1 &&
			"$zig" cc -o "$exe" "$host_obj" "$exe.a" -lm >>"$log" 2>&1
	fi
	[ -x "$exe" ] || { cat "$log" >&2; echo "spec-$host: $src did not build" >&2; return 1; }
}

# The time limit of one run: the walk's frames take longer (the old dvui-test-walk gave a
# script 120 s).
limit=60
[ "$host" = dvui-walk ] && limit=120

# run_lines EXE SPEC LINES OUT [ENV...]: the verdict lines; exit 1 is a failed spec, which its
# golden may expect; more is a crash, the time limit or an end that is not clean. The Blitz
# driver gets the spec's path (BOINK_SPEC_SOURCE): its `allocs` lines key the limits of
# tests/blitz/alloc_limits.txt by it, as the harness did by the script's path.
run_lines() {
	local exe=$1 spec=$2 lines=$3 out=$4 flag=
	shift 4
	[ "$host" = blitz ] && flag=--boink-check
	env BOINK_SPEC_SOURCE="$spec" "$@" timeout $limit "$exe" --boink-spec "$lines" $flag >"$out" 2>"$out.err"
	local rc=$?
	[ $rc -le 1 ] || { cat "$out" "$out.err" >&2; echo "spec-$host: $lines: the runner exited $rc" >&2; return 1; }
}

# The runs of each spec: every --opt level of OPTS, then the variants of VARIANTS. The DVUI
# drivers run each spec at --opt speed and dev, as the old dvui-test-engine and dvui-test-walk
# ran the tests/dvui scripts (SP4b); the Blitz host at dev, but the specs of tests/blitz/ at
# speed, as scripts/blitz.sh built their apps for the harness suites (`roc build`'s
# default; SP4c): their `allocs` lines check limits measured on that build
# (tests/blitz/alloc_limits.txt), which a dev build exceeds. service_steady at speed only: its
# step allocates nothing there, and once (the step's function) in a dev build.
opts="speed dev"
opts_of() { # SPEC: its --opt levels on this runner
	if [ "$host" != blitz ]; then case $1 in tests/spec/specs/service_steady.scm) echo speed ;; *) echo "speed dev" ;; esac; else case $1 in tests/blitz/* | tests/dvui/sched/*) echo speed ;; *) echo dev ;; esac; fi
}
# VARIANTS: `RUNNER|SPEC|OPTS|ENV|APP`, a run of SPEC (`*`: every spec the runner builds an
# app for) again at each of OPTS with ENV (`NAME=VALUE ...`) and, when APP is given, on APP in
# place of the spec's app. The matrix of the old dvui-test-walk (docs/BOINK_SPECS.md 6.8):
# DVUI's own layout for its deprecation period (BOINK_LAYOUT=dvui; the rect goldens under
# tests/dvui/goldens/dvui/), HiDPI (2x physical pixels; rects in logical px), and todos' look
# from its CSS-styled variant and through the full cascade (the same goldens).
VARIANTS='dvui-walk|*|speed dev|BOINK_LAYOUT=dvui|
dvui-walk|tests/dvui/scripts/layout.scm|speed|BOINK_SCALE=2|
dvui-walk|tests/dvui/scripts/windows.scm|speed|BOINK_SCALE=2|
dvui-walk|tests/dvui/scripts/todos-look.scm|speed dev||tests/dvui/apps/todos_css.roc
dvui-walk|tests/dvui/scripts/todos-look.scm|speed dev|BOINK_LAYOUT=dvui|tests/dvui/apps/todos_css.roc
dvui-walk|tests/dvui/scripts/todos-look.scm|speed dev|BOINK_CSS_FULL=1|
dvui-walk|tests/dvui/scripts/todos-look.scm|speed dev|BOINK_CSS_FULL=1 BOINK_LAYOUT=dvui|'

# The sched specs (tests/dvui/sched, SP4e; docs/BOINK_SPECS.md 6.10): a spec with a task-trace
# golden DIR/NAME.trace beside it runs at BOINK_SIM_SEED 0 (same-time timers in start order),
# where its verdict lines and the trace lines on standard error (`  @T ...`) must equal the
# goldens, then at seeds 1 to 20 (same-time timers in a seeded order, DESIGN.md R5), where
# its verdict lines must equal the golden still (the old tests/dvui/sched/run.sh and
# tests/blitz/sched/run.sh). One trace golden for both drivers: the traces of the Blitz
# and DVUI task layers are equal. BLESS=1 writes NAME.trace too.
SEEDS=20
# The hole and keys calls of a whole seed-0 run on the Blitz host (`[host] calls N` on standard
# error) at most these (the old SCHED_CALLS of scripts/blitz.sh): `SPEC MAX`. The ticker's
# rows are in `Html.scope("@local", ...)` under a pair scope (W6, docs/gpu/blitz-design.md 12,
# "Q12"): 233 is the W6 gate; rules: 139 calls with the DVUI app's labels (C4h), 902 without,
# 160 the gate; F4's task-mode steps (first!, Fut.cancel!, ctx.root(), 31 steps, most of them
# writes of a row under the `rows` scope, and an added row) made it 237, so 270 is the gate.
CALLS='tests/dvui/sched/ticker.scm 233
tests/dvui/sched/rules.scm 270'

# trace_lines ERR: the task trace of a run's standard error.
trace_lines() { grep '^  @' "$1"; }

# sweep EXE SPEC LINES GOT WHAT: the trace golden at seed 0 (GOT, the seed-0 run, passed its
# verdict compare), then the verdict lines at seeds 1 to SEEDS.
sweep() {
	local exe=$1 s=$2 lines=$3 got=$4 what=$5 trace=${2%.scm}.trace seed out
	if [ -n "${BLESS:-}" ]; then
		trace_lines "$got.err" >"$trace"
		echo "spec-$host: wrote $trace"
		return 0
	fi
	if ! diff -u --label "$trace" --label "$host seed 0" "$trace" <(trace_lines "$got.err") >&2; then
		echo "spec-$host: $what: the task trace at seed 0 differs from $trace (BLESS=1 rewrites it)" >&2
		return 1
	fi
	if [ "$host" = blitz ]; then
		local max calls
		max=$(awk -v s="$s" '$1 == s { print $2 }' <<<"$CALLS")
		if [ -n "$max" ]; then
			calls=$(sed -n 's/^\[host\] calls \([0-9]*\)$/\1/p' "$got.err" | tail -1)
			if [ -z "$calls" ] || [ "$calls" -gt "$max" ]; then
				echo "spec-$host: $what: ${calls:-no} hole calls, the limit is $max (CALLS)" >&2
				return 1
			fi
			echo "spec-$host: $what: $calls hole calls (limit $max)"
		fi
	fi
	seed=1
	out=$got.seed
	while [ $seed -le $SEEDS ]; do
		run_lines "$exe" "$s" "$lines" "$out" BOINK_SIM_SEED=$seed || return 1
		if ! scripts/spec-verdict.sh "$host" "$s" "$out"; then
			echo "spec-$host: $what at seed $seed: the verdict lines differ (replay: BOINK_SIM_SEED=$seed $exe --boink-spec $lines)" >&2
			return 1
		fi
		seed=$((seed + 1))
	done
	echo "spec-$host: $what: the trace equal at seed 0, the verdict lines at seeds 1 to $SEEDS"
}

# run_spec SPEC OPT ENV APP: one run of SPEC (ENV and APP as in VARIANTS) and its compare.
bad=0
built=" "
run_spec() {
	local s=$1 opt=$2 vars=$3 app=$4 name lines got exe what
	name=$(key "$s")
	lines=$work/lines/$name
	got=$work/out/$name.$host.$opt$(echo "${vars:+.$vars}${app:+.$(basename "$app" .roc)}" | tr ' =/' '_-_')
	what=$s
	[ "$host" = blitz ] || what="$what --opt=$opt"
	[ -n "$vars" ] && what="$what $vars"
	[ -n "$app" ] && what="$what on $app"
	if [ -f "$lines.refused" ]; then
		# The runner runs nothing of the spec: its verdict lines come from Emit.driver.
		cp "$lines.refused" "$got"
	else
		[ -n "$app" ] || app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines.txt" | head -1)
		exe=$work/bin/$(echo "$app" | tr / _ | sed 's/\.roc$//').$opt
		case $built in *" $app.$opt "*) ;; *)
			build_app "$root" "$app" "$exe" "$opt" || { bad=1; return; }
			built="$built$app.$opt "
		esac
		# Each run its own saves. The files of an app are in the directory of its name.
		if [ "$host" != dvui-walk ]; then
			rm -rf "$got.data"
			vars="XDG_DATA_HOME=$got.data${vars:+ $vars}"
			# NAME_dvui.roc is NAME.roc in DVUI's tags: the same files.
			assets=${app%.roc} assets=${assets%_dvui}/assets
			[ ! -d "$assets" ] || vars="BOINK_ASSETS=$root/$assets $vars"
		fi
		# The facts and answers of a program with no libboink_media beside it.
		[ "$s" != tests/dvui/specs/facts.scm ] || vars="BOINK_MEDIA_LIB=/nonexistent${vars:+ $vars}"
		# The spec of the app with no GPU: no adapter for wgpu.
		[ "$s" != tests/blitz/mandelbrot/nogpu.scm ] || vars="WGPU_BACKEND=metal${vars:+ $vars}"
		# A sched spec's first run is at seed 0 (`BOINK_SIM_SEED` wins over the setup's).
		[ -f "${s%.scm}.trace" ] && vars="BOINK_SIM_SEED=0${vars:+ $vars}"
		# shellcheck disable=SC2086 # ENV is a list of NAME=VALUE words.
		run_lines "$exe" "$s" "$lines.txt" "$got" $vars || { bad=1; return; }
	fi
	if scripts/spec-verdict.sh "$host" "$s" "$got"; then
		echo "spec-$host: $what ok ($(tail -1 "$got"))"
		if [ -f "${s%.scm}.trace" ] && [ ! -f "$lines.refused" ]; then
			sweep "$exe" "$s" "$lines.txt" "$got" "$what" || { echo "spec-$host: $what FAILED" >&2; bad=1; }
		fi
	else
		echo "spec-$host: $what FAILED" >&2
		bad=1
	fi
}

# With --mutants no spec runs: the mutants need only the step lines.
[ $only_mutants = 1 ] && opts=
for opt in $opts; do
	for s in "${specs[@]}"; do
		case " $(opts_of "$s") " in *" $opt "*) ;; *) continue ;; esac
		run_spec "$s" "$opt" "" ""
		[ -f "$work/lines/$(key "$s").txt" ] || continue
		while IFS='|' read -r runner spec vopts vars app; do
			[ "$runner" = "$host" ] || continue
			[ "$spec" = '*' ] || [ "$spec" = "$s" ] || continue
			case " $vopts " in *" $opt "*) run_spec "$s" "$opt" "$vars" "$app" ;; esac
		done <<<"$VARIANTS"
	done
done
# The counts of the checkpoints (BOINK_SPECS 17.5): the react lines of the specs this run ran
# against their records.
if [ $only_mutants = 0 ] && ! scripts/react.sh check --runner "$host" --out "$work" "${specs[@]}"; then
	echo "spec-$host: the counts differ from the records (scripts/react.sh check)" >&2
	bad=1
fi
# An app without assets, sounds, text and saves does not load libboink_media, also when the
# library is there; the asset app is the control. The loader's log (LD_DEBUG) names each file
# that it loads. In parts, the specs of the two apps are in different ones, so the first part of the
# mutants builds both and has this check.
loads_media() { # SPEC: a run of the spec's app loads the library
	local lines=$work/lines/$(key "$1").txt app exe
	app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines" | head -1)
	exe=$work/bin/$(tr / _ <<<"${app%.roc}").dev
	[ -x "$exe" ] || build_app "$root" "$app" "$exe" dev || return 2
	# The DVUI spec host checks with no flag.
	LD_DEBUG=files timeout $limit "$exe" --boink-spec "$lines" $([ "$host" = dvui ] || echo --boink-check) 2>&1 | grep -a 'file=[^ ]*libboink_media' >/dev/null
}
with=tests/spec/specs/asset_files.scm
without=tests/spec/specs/controls.scm
[ "$host" != dvui ] || without=tests/dvui/specs/tasks.scm
if [ "$host" != dvui-walk ] && [ "$(uname -s)" = Linux ] && { [ $only_mutants = 0 ] || in_part 1; } && [[ " ${specs[*]} " == *" $without "* && " ${specs[*]} " == *" $with "* ]]; then
	loads_media "$with"; with=$?
	loads_media "$without"; without=$?
	if [ $with != 0 ]; then echo "spec-$host: the asset app did not load libboink_media: the check is broken" >&2; bad=1
	elif [ $without != 1 ]; then echo "spec-$host: an app without assets loads libboink_media" >&2; bad=1
	else echo "spec-$host: an app without assets does not load libboink_media"; fi
fi
# An app without the field `editor` in `main` has none of the code of editor.zig, when the link
# drops what the app does not reach, as roc's link of a released app does. A build with --opt=dev
# keeps the call, so it has the code. The app of the editor specs is the control. In parts, the first part of the mutants
# has this check, as above.
if [ "$host" = dvui-walk ] && { [ $only_mutants = 0 ] || in_part 1; } && [[ " ${specs[*]} " == *" tests/spec/specs/editor.scm "* && " ${specs[*]} " == *" tests/dvui/scripts/editor_unlinked.scm "* ]]; then
	has_editor() { # APP
		local exe
		exe=$work/bin/$(tr / _ <<<"${1%.roc}").speed
		[ -f "$exe.a" ] || build_app "$root" "$1" "$exe" speed || return 2
		"$zig" cc -Wl,--gc-sections -o "$work/gc" "$host_obj" "$exe.a" -lm || return 2
		nm "$work/gc" | grep ' editor\.' >/dev/null
	}
	has_editor tests/spec/editor/dvui/app.roc; with_field=$?
	has_editor tests/dvui/apps/editor_unlinked.roc; without_field=$?
	if [ $with_field != 0 ]; then echo "spec-$host: the editor app has no symbol of editor.zig: the check is broken" >&2; bad=1
	elif [ $without_field != 1 ]; then echo "spec-$host: an app without \`editor: {}\` has code of editor.zig" >&2; bad=1
	else echo "spec-$host: an app without \`editor: {}\` has no code of editor.zig"; fi
fi
[ $bad = 0 ] || { echo "spec-$host: FAIL ($SECONDS s)" >&2; exit 1; }

# --mutants K/N: the mutants below are numbered from 1 in their order, and this run takes those
# whose number is K modulo N (all of them without K/N). pick: the next number, and whether this
# run takes it.
taken=0 ran=0
pick() {
	taken=$((taken + 1))
	in_part $taken || return 1
	ran=$((ran + 1))
}

# build_mutant SPEC OLD NEW: the spec's app of this runner with OLD made NEW (once), in a copy
# of the tree's layout (the packages and platforms linked), built into $work/bin/mutant-NAME.
# With `mutant_of` set (kill_template_mutant), OLD is in that file of the app, not in app.roc.
build_mutant() {
	local s=$1 old=$2 new=$3 name lines app m
	name=$(basename "$s" .scm)
	lines=$work/lines/$(key "$s").txt
	app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines" | head -1)
	local file=${mutant_of:-$app}
	m=$work/mutant-$name
	rm -rf "$m"
	mkdir -p "$m/$(dirname "$app")"
	# The app's own files beside it (an imported stylesheet, its modules): a .roc file as a copy, as
	# roc refuses an import that a link takes out of the copy's tree (a mutant of a module beside it).
	for f in "$(dirname "$app")"/*; do [ "$f" = "$file" ] || case $f in *.roc) cp "$f" "$m/$f" ;; *) ln -s "$root/$f" "$m/$f" ;; esac; done
	ln -s "$root/platforms" "$m/platforms"
	ln -s "$root/packages" "$m/packages"
	python3 -I - "$file" "$m/$file" "$old" "$new" <<-'PY' || return 1
		import sys
		src, dst, old, new = sys.argv[1:]
		s = open(src).read()
		assert s.count(old) == 1, "the mutant does not apply (" + src + " changed)"
		open(dst, "w").write(s.replace(old, new))
	PY
	# At the spec's first --opt level (the build its golden and limits are for).
	set -- $(opts_of "$s")
	build_app "$m" "$app" "$work/bin/mutant-$name" "$1"
}

# kill_mutant SPEC OLD NEW WHAT [FIRST AT]: the spec's app with OLD made NEW must fail the spec,
# and with FIRST (an extended regular expression; AT names it) at its first failing line.
kill_mutant() {
	local s=$1 old=$2 new=$3 what=$4 first=${5:-} at=${6:-} name lines out
	pick || return 0
	name=$(basename "$s" .scm)
	lines=$work/lines/$(key "$s").txt
	build_mutant "$s" "$old" "$new" || return 1
	out=$work/out/$(key "$s").mutant
	run_lines "$work/bin/mutant-$name" "$s" "$lines" "$out" || return 1
	# Killed by its verdict lines, or (equal verdict lines) by its counts against the record
	# (scripts/react.sh check, BOINK_SPECS 17.5).
	local why=
	if scripts/spec-verdict.sh "$host" "$s" "$out" 2>/dev/null; then
		if scripts/react.sh check --runner "$host" --output "$out" "$s" >"$out.react" 2>&1; then
			echo "spec-$host: the mutant ($what) was not killed" >&2
			return 1
		fi
		why="by scripts/react.sh check: $(grep -m1 '^react ' "$out.react" | tr -s ' ')"
	fi
	if [ -n "$first" ] && ! grep -m1 -E '^(fail|error) ' "$out" | grep -qE "$first"; then
		echo "spec-$host: the mutant ($what) was not killed $at: $(grep -m1 -E '^(fail|error) ' "$out")" >&2
		return 1
	fi
	[ -n "$why" ] || why=$(grep -m1 -E '^(fail|error) ' "$out" | sed 's/ # .*//')
	echo "spec-$host: mutant ($what) killed: $why"
}

# kill_template_mutant SPEC FILE OLD NEW WHAT (DV14): kill_mutant with OLD in FILE, a template of
# the spec's app. It is killed only if the runner builds the templates with boink.
kill_template_mutant() {
	local mutant_of=$2
	kill_mutant "$1" "$3" "$4" "$5"
}

# kill_host_mutant SPEC MUTANT WHAT FIRST AT (ST1c, blitz; EV8, dvui-walk): the spec's own app on the spec
# host with BOINK_SPEC_MUTANT=MUTANT (a host mutant of store.rs, spec mode only) must fail the
# spec at FIRST (an extended regular expression; AT names it).
kill_host_mutant() {
	local s=$1 mutant=$2 what=$3 first=$4 at=$5 lines app exe out
	pick || return 0
	lines=$work/lines/$(key "$s").txt
	app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines" | head -1)
	set -- $(opts_of "$s")
	# One build of an app for all its host mutants (the mutant is an environment variable).
	exe=$work/bin/host-mutant-$(echo "$app" | tr / _ | sed 's/\.roc$//').$1
	[ -x "$exe" ] || build_app "$root" "$app" "$exe" "$1" || return 1
	out=$work/out/$(key "$s").host-mutant-$mutant
	run_lines "$exe" "$s" "$lines" "$out" BOINK_SPEC_MUTANT="$mutant" || return 1
	if ! grep -a -m1 -E '^(fail|error) ' "$out" | grep -qE "$first"; then
		echo "spec-$host: the host mutant ($what) was not killed $at: $(grep -a -m1 -E '^(fail|error) ' "$out" || echo 'it passed')" >&2
		return 1
	fi
	echo "spec-$host: host mutant ($what) killed: $(grep -a -m1 -E '^(fail|error) ' "$out" | sed 's/ # .*//')"
}

# kill_fatal_host_mutant SPEC MUTANT WHAT MSG (XS1d, blitz): the spec's own app on the spec host
# with BOINK_SPEC_MUTANT=MUTANT must end in the host's fatal error (exit 3) whose `[host] FATAL:`
# line matches MSG (an extended regular expression), not pass, fail a check or panic.
kill_fatal_host_mutant() {
	local s=$1 mutant=$2 what=$3 msg=$4 lines app exe out rc
	pick || return 0
	lines=$work/lines/$(key "$s").txt
	app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines" | head -1)
	set -- $(opts_of "$s")
	# One build of an app for all its host mutants (the mutant is an environment variable).
	exe=$work/bin/host-mutant-$(echo "$app" | tr / _ | sed 's/\.roc$//').$1
	[ -x "$exe" ] || build_app "$root" "$app" "$exe" "$1" || return 1
	out=$work/out/$(key "$s").host-mutant-$mutant
	env BOINK_SPEC_SOURCE="$s" BOINK_SPEC_MUTANT="$mutant" timeout $limit "$exe" --boink-spec "$lines" --boink-check >"$out" 2>"$out.err"
	rc=$?
	if [ $rc -ne 3 ] || ! grep -m1 '^\[host\] FATAL: ' "$out.err" | grep -qE "$msg"; then
		echo "spec-$host: the host mutant ($what) was not killed by the fatal error: exit $rc, $(grep -h -m1 -E '^\[host\] FATAL|panicked|^(fail|error) ' "$out.err" "$out" | head -1)" >&2
		return 1
	fi
	echo "spec-$host: host mutant ($what) killed: $(grep -m1 '^\[host\] FATAL: ' "$out.err" | cut -c1-200)"
}

# kill_trace_mutant SPEC OLD NEW WHAT (SP4e): the sched spec's app with OLD made NEW passes the
# spec's checks at seed 0 but its task trace differs from NAME.trace: the trace golden kills it.
kill_trace_mutant() {
	local s=$1 old=$2 new=$3 what=$4 name lines out
	pick || return 0
	name=$(basename "$s" .scm)
	lines=$work/lines/$(key "$s").txt
	build_mutant "$s" "$old" "$new" || return 1
	out=$work/out/$(key "$s").mutant
	run_lines "$work/bin/mutant-$name" "$s" "$lines" "$out" BOINK_SIM_SEED=0 || return 1
	scripts/spec-verdict.sh "$host" "$s" "$out" || { echo "spec-$host: the mutant ($what) failed a check, not only the trace" >&2; return 1; }
	if diff -q "${s%.scm}.trace" <(trace_lines "$out.err") >/dev/null; then
		echo "spec-$host: the mutant ($what) was not killed: its trace equals ${s%.scm}.trace" >&2
		return 1
	fi
	echo "spec-$host: mutant ($what) killed by the trace golden: $(diff "${s%.scm}.trace" <(trace_lines "$out.err") | grep -m1 '^[<>]')"
}

# kill_seed_mutant SPEC OLD NEW WHAT (SP4e): the sched spec's app with OLD made NEW (writes whose
# order follows same-time timers) passes the spec at seed 0, the start order, and a seed of the
# sweep gives other verdict lines: the seed sweep kills it (and only the sweep).
kill_seed_mutant() {
	local s=$1 old=$2 new=$3 what=$4 name lines exe golden out seed
	pick || return 0
	name=$(basename "$s" .scm)
	lines=$work/lines/$(key "$s").txt
	build_mutant "$s" "$old" "$new" || return 1
	exe=$work/bin/mutant-$name
	out=$work/out/$(key "$s").seed-mutant
	golden=${s%.scm}.verdict
	run_lines "$exe" "$s" "$lines" "$out" BOINK_SIM_SEED=0 || return 1
	scripts/spec-verdict.sh "$host" "$s" "$out" || { echo "spec-$host: the mutant ($what) failed at seed 0, not only in the sweep" >&2; return 1; }
	seed=1
	while [ $seed -le $SEEDS ]; do
		run_lines "$exe" "$s" "$lines" "$out" BOINK_SIM_SEED=$seed || return 1
		if ! scripts/spec-verdict.sh "$host" "$s" "$out" "$golden" 2>/dev/null; then
			echo "spec-$host: mutant ($what) killed by the seed sweep at seed $seed: $(grep -m1 -E '^(fail|error) ' "$out" | sed 's/ # .*//')"
			return 0
		fi
		seed=$((seed + 1))
	done
	echo "spec-$host: the mutant ($what) was not killed: its verdict lines are equal at seeds 0 to $SEEDS" >&2
	return 1
}

# spec-dvui-gpu: the GPU and frame loop host mutants of the DVUI spec host (tasks.zig `gpuMutant`), and no other.
if [ $mutant = 1 ] && [ $dvui_gpu = 1 ]; then
	kill_host_mutant tests/spec/specs/gpu_surface.scm dvui-gpu-unread "no picture read back after frame!" '^fail [0-9]* host "expect" "picture"' "at the first picture" || exit 1
	kill_host_mutant tests/spec/specs/gpu_owners.scm dvui-gpu-scope-kept "the Task resources of an ended task kept" '^fail [0-9]* until ' "at the probe of the freed buffer" || exit 1
	kill_host_mutant tests/spec/specs/gpu_kinds.scm dvui-gpu-free-ignored "a free (127) that frees nothing" '^fail [0-9]* until ' "at the stale handle" || exit 1
	f=tests/spec/specs/gpu_frame.scm
	kill_host_mutant $f dvui-frame-no-arrival "no arrival turn" '^fail [0-9]* expect-text' "at the first arrival turns" || exit 1
	kill_host_mutant $f dvui-frame-arrival-flag "an arrival turn list sent as a vsync list" '^fail [0-9]* expect-text' "at the render pass of an arrival list" || exit 1
	kill_host_mutant $f dvui-frame-hidden "turns while the window is hidden" '^fail [0-9]* expect-text' "at the hidden window" || exit 1
	kill_host_mutant $f dvui-frame-throttled "turns while the vsync source is throttled" '^fail [0-9]* expect-text' "at the throttled source" || exit 1
	kill_host_mutant $f dvui-frame-idle "Idle does not stop the loop" '^fail [0-9]* expect-text' "at the idle loop" || exit 1
	kill_host_mutant $f dvui-frame-size-ignored "a new size leaves the loop idle" '^fail [0-9]* expect-text' "at the new size" || exit 1
	kill_host_mutant $f dvui-frame-stats-kept "frame counters that a reset keeps" '^fail [0-9]* host "expect" "frame-stats"' "at the first counts" || exit 1
	kill_host_mutant $f dvui-frame-no-stats "no FrameStats report" '^fail [0-9]* expect-text' "at the counted turn" || exit 1
	kill_host_mutant $f dvui-frame-no-submit "kinds 136 and 137 not on DVUI" '^fail [0-9]* until ' "at the list of a task" || exit 1
	kill_host_mutant tests/blitz/gpu_target/surface.scm dvui-gpu-target-unread "no picture of a Target surface after a list" '^fail [0-9]* host "expect" "picture"' "at the first picture" || exit 1
	kill_host_mutant tests/spec/specs/gpu_send_dvui.scm dvui-gpu-no-wait "kind 138 (Gpu.wait!) not on DVUI" '^fail [0-9]* until ' "at the first waits" || exit 1
	kill_host_mutant tests/spec/specs/gpu_readback.scm dvui-post-closed-dropped "a post with no services gives no mail" '^fail [0-9]* until ' "at the facts of the run" || exit 1
	# The copied bytes of the frame boundary (perf-010 T7): a host that copies each list once more.
	kill_host_mutant tests/spec/specs/gpu_readback.scm dvui-list-copied "each command list copied once more" '^fail [0-9]* host "expect" "copies" "list_copied"' "at the copied list bytes" || exit 1
	mutant=0
fi
if [ $mutant = 1 ]; then
	# The counter without its +1 (SP3), and the timers app with a timer of 5 s, not 500 ms
	# (SP3b: `advance` moves the simulation's clock, the seed starts it).
	kill_mutant examples/counter_l3/specs/counter.scm "count: m.count + 1" "count: m.count + 0" "the counter without +1" || exit 1
	kill_mutant tests/spec/specs/timers.scm "ctx.after!(500," "ctx.after!(5000," "the timer of 5 s" || exit 1
	# DV14: the counter template without its +1 (the DVUI drivers build it with boink).
	if [ "$host" != blitz ]; then
		kill_template_mutant examples/dvui/counter/specs/counter.scm examples/dvui/counter/Counter.boink "count = count + 1" "count = count + 0" "the counter template without +1" || exit 1
	fi
	# The leave guard on DVUI (nav.zig): a host Back and a host push that pass a mounted guard.
	if [ "$host" != blitz ]; then
		kill_host_mutant tests/dvui/scripts/leave.scm dvui-leave-navigate-ignored "a push that ignores the leave guard" '^fail [0-9]* expect-text css "#held" "push /link"' "at the held push of navigate" || exit 1
		kill_host_mutant tests/dvui/scripts/leave.scm dvui-leave-back-ignored "a Back that ignores the leave guard" '^fail [0-9]* expect-text css "#held" "pop /"' "at the held Back" || exit 1
	fi
	# The labeled refresh of the frame loop (R4).
	if [ "$host" = dvui ]; then
		kill_host_mutant tests/spec/specs/frame_write.scm dvui-frame-no-refresh "no labeled refresh after a turn" '^fail [0-9]* advance ' "at the first turn" || exit 1
		kill_host_mutant tests/spec/specs/frame_tell.scm dvui-tell-dropped "a text of the page that the frame loop does not get" '^fail [0-9]* expect-text' "at the first text" || exit 1
		kill_host_mutant tests/spec/specs/frame_wake.scm dvui-wake-late "a \`Wake\` that waits for the next refresh" '^fail [0-9]* expect-text css "#heard"' "at the text of the task" || exit 1
	fi
	# The state lists and the counters of a turn and of a service step (perf-010 T4 to T6): a step
	# that keeps a second holder of its list copies the list at each turn or message.
	if [ "$host" = dvui ] || [ "$host" = blitz ]; then
		kill_template_mutant tests/spec/specs/frame_state.scm tests/spec/frame_state/State.roc 'hold: Bool.False, list: Encoder.new({})' 'hold: Bool.True, list: Encoder.new({})' "a step that holds its list twice from the start" || exit 1
	fi
	if [ "$host" = dvui ]; then
		kill_template_mutant tests/spec/specs/service_steady.scm tests/spec/service_steady/Steady.roc 'Worker.service("steady", start, step_of(Bool.False))' 'Worker.service("steady", start, step_of(Bool.True))' "a steady service that holds its list twice" || exit 1
	fi
	# `Post` and mail (W3, hostlib/jobs and tasks.zig).
	if [ "$host" = dvui ]; then
		f=tests/spec/specs/service_frame.scm
		kill_host_mutant $f dvui-service-no-post "the posts of a frame not sent" '^fail [0-9]* expect-text' "at the first answer" || exit 1
		kill_host_mutant $f dvui-service-mail-dropped "the mail not given to the frame" '^fail [0-9]* expect-text' "at the first answer" || exit 1
		kill_host_mutant $f dvui-service-mail-no-arrival "no arrival turn for mail" '^fail [0-9]* expect-text' "at the arrival turn" || exit 1
		kill_host_mutant $f dvui-service-pass-posts "posts of a render pass in an arrival list sent" '^fail [0-9]* expect-text' "at the list with a pass" || exit 1
		kill_host_mutant $f dvui-service-no-report "no ServiceLost report" '^fail [0-9]* expect-text' "at the crash" || exit 1
		kill_host_mutant $f dvui-service-close-kept "a close that closes nothing" '^fail [0-9]* expect-text' "at the close" || exit 1
	fi
	# The form wiring on DVUI (BOINK_SPEC_MUTANT on both spec hosts): no `blur` when a text input
	# loses the focus, focus requests dropped, `maxlength` ignored; on the walk also no error border.
	if [ "$host" != blitz ]; then
		kill_host_mutant examples/dvui/form/specs/invalid.scm dvui-blur-unsent "no blur from a text input" '^fail 5 expect-text css "#name-issue" "At least 2 characters"' "at the issue after the blur" || exit 1
		kill_host_mutant examples/dvui/form/specs/invalid.scm dvui-focus-ignored "focus requests dropped" '^fail [0-9]* expect-focused label "Name"' "at the focus after the invalid submit" || exit 1
		kill_host_mutant examples/dvui/form/specs/invalid.scm dvui-maxlength-ignored "maxlength ignored" '^fail [0-9]* expect-attr label "Name" "value" "Annabel Smit"' "at the cut name" || exit 1
	fi
	# Text areas (walk.zig): `wrap="clip"` ignored, and a long text laid out whole in each frame.
	if [ "$host" = dvui-walk ]; then
		kill_host_mutant tests/dvui/scripts/textarea.scm dvui-entry-wraps "a text area that breaks the lines it must keep" '^fail 5 expect-text css "#result" ' "at the line under the first" || exit 1
		kill_host_mutant tests/dvui/scripts/textarea.scm dvui-entry-uncached "a long text with no kept layout" '^fail [0-9]* host "expect" "cached_entries"' "at the kept layout" || exit 1
		# The code editor (editor.zig).
		kill_host_mutant tests/dvui/scripts/editor_busy.scm dvui-editor-one-frame "keys after an arrow key that go in with it" '^fail 8 expect-text css "#text" ' "at the keys of one frame" || exit 1
		kill_host_mutant tests/dvui/scripts/editor_busy.scm dvui-editor-obeys-echo "the app's copy of the selection moves the caret" '^fail 8 expect-text css "#text" ' "at the keys of one frame" || exit 1
		kill_host_mutant tests/dvui/scripts/editor_busy.scm dvui-editor-keeps-refused "an edit that the app refused stays in the editor" '^fail 1[0-9] expect-text css "#text" ' "after the refused key" || exit 1
		kill_host_mutant tests/dvui/specs/editor.scm dvui-editor-in-crlf "a caret between the bytes of a CRLF" '^fail 29 expect-text css "#place" ' "at the caret after the line end" || exit 1
	fi
	if [ "$host" = dvui-walk ]; then
		kill_host_mutant examples/dvui/form/specs/invalid.scm dvui-invalid-undrawn "no error border" '^fail 7 host "expect" "styles"' "at the styles of the invalid name" || exit 1
	fi
	# DV3: the router on DVUI (nav.zig, BOINK_SPEC_MUTANT on the spec host): events of the history that
	# reach no `boink.nav` port, and Back and Forward gestures that move nothing.
	if [ "$host" = dvui ]; then
		kill_host_mutant examples/dvui/routes/specs/routes.scm dvui-nav-events-dropped "router events that reach no port" '^fail [0-9]* expect-document-title "About"' "at the title of the first push" || exit 1
		kill_host_mutant examples/dvui/routes/specs/routes.scm dvui-nav-gestures-ignored "Back and Forward gestures that move nothing" '^fail [0-9]* expect-current-location "/"' "at the location after the first back" || exit 1
	fi
	# SP3c: the walk's keys (a key handler that logs another key).
	if [ "$host" = dvui-walk ]; then
		kill_mutant tests/dvui/specs/walk.scm 'log: "key ${e.key}"' 'log: "key ${e.key}?"' "the key handler logging another key" || exit 1
		# EV8: the walk's pointer events (pointer.zig, BOINK_SPEC_MUTANT on the walk spec host): a
		# row's click before the change of the checkbox in it (G4), `|capture` ignored (G7), a
		# frame's moves with their last sample only, `local` in window coordinates.
		kill_host_mutant tests/spec/specs/pointer_values.scm dvui-click-before-change "a row's click before its checkbox's change" '^fail 2 expect-text css "#l1" ' "at the first row's log" || exit 1
		kill_host_mutant tests/spec/specs/pointer.scm dvui-capture-ignored "|capture ignored" '^fail 39 expect-text css "#dragout" ' "at the move of the captured drag" || exit 1
		kill_host_mutant tests/dvui/specs/pointer_dvui.scm dvui-samples-last-only "a frame's moves with the last sample only" '^fail 2 expect-text css "#inkout" ' "at the stroke's samples" || exit 1
		kill_host_mutant tests/dvui/specs/pointer_dvui.scm dvui-local-of-window "local in window coordinates" '^fail 2 expect-text css "#inkout" ' "at the press's local point" || exit 1
		# R3: the facts of core Controls (controls.zig).
		f=tests/spec/specs/controls.scm
		kill_host_mutant $f dvui-controls-typed-counted "a key in a text field is the game's" '^fail [0-9]* expect-text css "#shown" ' "at the facts" || exit 1
		kill_host_mutant $f dvui-controls-edges-kept "the presses kept past their turn" '^fail [0-9]* expect-text css "#shown" ' "at the facts" || exit 1
		kill_host_mutant $f dvui-controls-delta-kept "the motion kept past its turn" '^fail [0-9]* expect-text css "#shown" ' "at the facts" || exit 1
		kill_host_mutant $f dvui-controls-button-anywhere "a press off the surface counts" '^fail [0-9]* expect-text css "#shown" ' "at the facts" || exit 1
		kill_host_mutant $f dvui-controls-blur-kept "a lost focus releases no key" '^fail [0-9]* expect-text css "#shown" ' "at the facts" || exit 1
		kill_host_mutant $f dvui-controls-no-raw-motion "no motion under the lock" '^fail [0-9]* expect-text css "#shown" ' "at the facts" || exit 1
	fi
	# SP3e: the typed parity checks, one app mutant per family, each killed at its typed check
	# (scripts/spec-web.sh kills the same mutants on the web runner).
	if [ "$host" = blitz ]; then
		while IFS='|' read -r -u 3 spec old new check what; do
			case $spec in '#'* | '') continue ;; esac
			kill_mutant "$spec" "$old" "$new" "$what" "^fail [0-9]* $check " "at $check" || exit 1
		done 3<scripts/spec-parity-mutants.txt
		# SP4c: the two mutants of examples/blitz/todos_l3/todos.roc that scripts/blitz.sh's sets and
		# allocs ran against tests/blitz/m3/todos.txt. A `left` that copies the list first
		# (one more allocation per update) fails on its allocation limits; a toggle under
		# `[].done` that also changes the todo's key fails the engine's debug check.
		kill_mutant tests/blitz/m3/todos.scm 'left = |m| m.todos.keep_if' 'left = |m| m.todos.map(|t| t).keep_if' "one more copy per update" '^fail [0-9]* host "allocs" ' "at an allocs line" || exit 1
		kill_mutant tests/blitz/m3/todos.scm '{ ..t, done: v == "true" }).writes("[].done")' '{ ..t, done: v == "true", id: "${t.id}x" }).writes("[].done")' "a toggle under [].done that changes a key" 'broken promise: item label' "by the item label check" || exit 1
		# ST1c: the store's host mutants (store.rs, BOINK_SPEC_MUTANT), each killed at its step.
		kill_host_mutant examples/stopwatch_l3/specs/reload.scm set-noop "a set (71) that writes nothing" '^fail 5 expect-storage ' "at expect-storage" || exit 1
		# ST5: bytes (75) kept as they are, not as base64 text (stored_msgpack.scm step 7).
		kill_host_mutant tests/spec/specs/stored_msgpack.scm bytes-raw "bytes (75) kept raw, not as base64" '^fail 7 expect-storage ' "at the base64 text of the count" || exit 1
		kill_host_mutant examples/stopwatch_l3/specs/reload.scm reload-keeps-engine "a reload that keeps the engine" '^fail 7 expect-subs ' "at expect-subs after the reload" || exit 1
		kill_host_mutant tests/blitz/specs/files.scm files-no-handle "files with no handle" '^fail 6 expect-text ' "at the read of the picked file" || exit 1
		kill_host_mutant tests/blitz/specs/files.scm save-unrecorded "a save (82) not recorded" '^fail 12 expect-saved ' "at expect-saved" || exit 1
		kill_host_mutant tests/blitz/specs/files.scm digest-sha1 "a digest (81) of SHA-1 for SHA-256" '^fail 7 expect-text ' "at the hash" || exit 1
		# NV1: an ignored call that gives a line every time (ignored.rs), and an app whose port
		# is never sent.
		kill_host_mutant tests/blitz/ignored/ignored.scm ignored-every-time "an ignored call that is a line every time" '^fail 7 host "expect" "log" #' "at the second port_send!" || exit 1
		kill_mutant tests/blitz/ignored/ignored.scm 'ctx.port_send!("level", "1")' '{}' "an app that sends no port" '^fail [0-9]* host "expect" "log" "ignored port_send!' "at the port's line" || exit 1
		# The frame loop and the command list (game.rs, BOINK_SPEC_MUTANT): the Blitz twins of the
		# web's game.js mutants (scripts/spec-web-gpu.sh).
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-no-windows "a window binds the whole buffer" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-window-size-0 "a window of size 0 is 0 bytes" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-no-stride-check "no stride check of a window" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-no-usage-rule "the usage rule is left to the GPU library" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-write-direct "every write goes straight to its buffer" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-copy-swapped "the offsets of a copy are swapped" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-clear-all "a clear clears the whole buffer" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-read-at-0 "a read copies from offset 0" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-stamp-frame-swapped "an answer has the frame for the stamp" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-grid-yz-swapped "the y and z of a grid are swapped" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_commands.scm game-limits-align "the limits give another window alignment" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_atomics.scm game-floor-groups "the workgroups of a dispatch are rounded down" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-answers-twice "an answer is given twice" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-frame-after "an answer has the frame after its list" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-no-arrival "no arrival turn" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-arrival-render-unsupported "a render op in an arrival turn is Unsupported" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-unrun-dropped "the reads of a list that did not run are dropped" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-post-silent "a Post gets no answer" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		# The copied bytes of the frame boundary and the counters of a turn (perf-010 T6, T7).
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-list-copied "each command list copied before its replay" '^fail [0-9]* host "expect" "copies" "list_copied"' "at the copied list bytes" || exit 1
		kill_host_mutant tests/spec/specs/frame_state.scm game-stats-kept "frame counters that a reset keeps" '^fail [0-9]* host "expect" "frame-stats"' "at the first counts" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-usage "the Indirect usage is not checked" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-align "the indirect offset is not checked" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-end "the end of the indirect arguments is not checked" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-draw-words "an indirect draw takes 3 argument words" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-indexed-words "an indexed indirect draw takes 4 argument words" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-dispatch-offset "an indirect dispatch ignores the offset" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-draw-offset "an indirect draw ignores the offset" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-indexed-offset "an indexed indirect draw ignores the offset" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-indirect-own "a dispatch writes its own argument buffer" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_pass.scm game-resolve-unchecked "a resolve target of another size is not refused" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/gpu_pass.scm game-write-level-ignored "a texture write goes to level 0" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant tests/spec/specs/host_ports.scm game-host-post-mail "a post to a host port gives mail" '^fail [0-9]* expect-text ' "at the other mail" || exit 1
		kill_host_mutant tests/spec/specs/gpu_indirect.scm game-limits-no-indirect "the limits report no indirect ops" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		# Sent lists (game.rs, `Gpu.send!` and `Gpu.wait!`).
		f=tests/spec/specs/gpu_send_results.scm
		kill_host_mutant $f game-wait-oldest "wait! gives the oldest ticket, not the one asked for" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant $f game-send-error-dropped "the error of a sent list is dropped" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant $f game-no-timestamps "no timestamps are asked for" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		f=tests/spec/specs/gpu_send.scm
		kill_host_mutant $f game-submit-no-wait "a submit with no read does not wait" '^fail [0-9]* (until [0-9]* )?expect-text ' "while the GPU is held" || exit 1
		f=tests/spec/specs/gpu_send_place.scm
		kill_host_mutant $f game-ahead-ignored "ahead is ignored" '^fail [0-9]* (until [0-9]* )?expect-text ' "while the GPU is held" || exit 1
		kill_host_mutant $f game-ahead-per-app "the lists in flight count for the app" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the other task's send" || exit 1
		kill_host_mutant tests/spec/specs/gpu_send_cancel.scm game-cancel-sends "a canceled send submits" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the counter" || exit 1
		kill_host_mutant tests/spec/specs/gpu_send_freed.scm game-send-before-place "a list is checked before the wait for its place" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the freed handle" || exit 1
		f=tests/spec/specs/gpu_send_limit.scm
		kill_host_mutant $f game-sent-all-kept "every ended list is kept" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		kill_host_mutant $f game-sent-drops-read "a list with a read is dropped too" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		f=tests/spec/specs/gpu_send_scope.scm
		kill_host_mutant $f game-ticket-kept "a ticket outlives its scope" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the wait after the scope" || exit 1
		kill_host_mutant $f game-send-silent "a failed list nobody waited for is silent" '^fail [0-9]* host "expect" "log" ' "at the log line" || exit 1
		kill_host_mutant $f game-send-silent "a failed list that nobody waits for is silent" '^fail [0-9]* host "expect" "log" ' "at the log line" || exit 1
		# The facts of core Controls (controls.rs).
		f=tests/spec/specs/controls.scm
		kill_host_mutant $f controls-typed-counted "the keys of a text field count" '^fail [0-9]* expect-text ' "at the facts after the field" || exit 1
		kill_host_mutant $f controls-composing-counted "the keys of a composition count" '^fail [0-9]* expect-text ' "at the facts after the composition" || exit 1
		kill_host_mutant $f controls-edges-kept "the press edges are kept" '^fail [0-9]* expect-text ' "at the second frame after the tap" || exit 1
		kill_host_mutant $f controls-delta-kept "the motion is kept" '^fail [0-9]* expect-text ' "at the summed motion" || exit 1
		kill_host_mutant $f controls-button-anywhere "a press off the surface counts" '^fail [0-9]* expect-text ' "at the press off the surface" || exit 1
		kill_host_mutant $f controls-blur-kept "a lost focus releases nothing" '^fail [0-9]* expect-text ' "at the keys after the lost focus" || exit 1
		kill_host_mutant $f controls-no-raw-motion "no raw motion under the lock" '^fail [0-9]* expect-text ' "at the motion under the lock" || exit 1
		kill_host_mutant tests/spec/specs/gpu_readback.scm game-no-loop "no frame loop" '^fail [0-9]* (until [0-9]* )?expect-text ' "at the result line" || exit 1
		# Render (render.rs, game.rs): the Blitz twins of the web's render mutants.
		f=tests/spec/specs/gpu_render.scm
		kill_host_mutant $f render-no-cache "a second equal pipeline is made again" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-no-depth-test "a pipeline with no depth test" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-no-depth "no depth attachment" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-keep-clears "Keep clears the target" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-offsets-zero "the dynamic offsets are dropped" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-one-instance "an indexed draw of one instance" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-no-scissor "no scissor" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-no-viewport "no viewport" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-no-blend "no blending" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-write-rows "the rows of WriteTexture are read without their padding" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-write-origin "WriteTexture writes at the origin" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-write-bounds "a write past the edge is left to the GPU library" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-depth-size "a depth texture of another size is used" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-outside-pass "a draw outside a pass is taken" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-pass-in-pass "a pass inside a pass is taken" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-compute-in-pass "a dispatch inside a pass is taken" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-open-pass "an open pass is taken" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-sampled-target "a texture with no Target usage is a target" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant $f render-two-modes "a surface name in two modes" '^fail [0-9]* (until [0-9]* )?expect-text ' "at a picture or an error" || exit 1
		kill_host_mutant tests/blitz/gpu_target/surface.scm render-target-size-kept "a Target surface that keeps its size" '^fail [0-9]* host "surface-center" ' "at the wider canvas" || exit 1
		kill_host_mutant tests/spec/specs/frame_write.scm game-no-refresh "no labeled refresh after a turn" '^fail [0-9]* advance ' "at the first turn" || exit 1
		kill_host_mutant tests/blitz/specs/frame_size.scm game-size-ignored "a new size leaves the frame loop idle" '^fail [0-9]* expect-text' "at the new size" || exit 1
		kill_host_mutant tests/spec/specs/frame_tell.scm tell-dropped "a text of the page that the frame loop does not get" '^fail [0-9]* expect-text' "at the first text" || exit 1
		kill_host_mutant tests/spec/specs/frame_wake.scm game-wake-late "a \`Wake\` that waits for the next refresh" '^fail [0-9]* expect-text css "#heard"' "at the text of the task" || exit 1
		# The services (jobs/services.rs, game.rs): the Blitz twins of the DVUI mutants above.
		f=tests/spec/specs/service_frame.scm
		kill_host_mutant $f service-no-post "the posts of a frame not sent" '^fail [0-9]* expect-text' "at the first answer" || exit 1
		kill_host_mutant $f service-mail-dropped "the mail not given to the frame" '^fail [0-9]* expect-text' "at the first answer" || exit 1
		kill_host_mutant $f service-mail-no-arrival "no arrival turn for mail" '^fail [0-9]* expect-text' "at the arrival turn" || exit 1
		kill_host_mutant $f service-pass-posts "posts of a render pass in an arrival list sent" '^fail [0-9]* expect-text' "at the list with a pass" || exit 1
		kill_host_mutant $f service-no-report "no ServiceLost report" '^fail [0-9]* expect-text' "at the crash" || exit 1
		kill_host_mutant $f service-close-kept "a close that closes nothing" '^fail [0-9]* expect-text' "at the close" || exit 1
		# RT5: the router's port on Blitz (nav.rs): a link inside the app that is no navigation, and a
		# Back that moves nothing. FM5: `ctx.focus!` that takes the last match for the first, and an
		# AccessKit tree with no invalid state.
		kill_host_mutant examples/navigation_l3/specs/navigation_blitz.scm nav-links-not-taken "a link inside the app that is no navigation" '^fail [0-9]* expect-current-location "/navigation_l3/about"' "at the link's location" || exit 1
		kill_host_mutant examples/navigation_l3/specs/navigation_blitz.scm nav-go-ignored "a Back that moves nothing" '^fail [0-9]* back' "at the first Back" || exit 1
		# RT11: leave guards that hold every part of the URL (nav.rs `holds`): a query push under a
		# Path guard is held.
		kill_host_mutant tests/spec/specs/leave.scm leave-levels-ignored "leave guards that hold every part of the URL" '^fail [0-9]* expect-current-location "/\?tab=2"' "at the query push" || exit 1
		kill_host_mutant tests/blitz/forms_a11y/forms.scm focus-picks-last "a focus on the last match, not the first" '^fail [0-9]* expect-focused css "#name"' "at the first invalid field" || exit 1
		# MR3: the focus a task asked for (the focus effect of a form) waits for the next event.
		kill_host_mutant tests/blitz/forms_effect/focus.scm task-focus-waits "a focus a task asked for waits for the next event" '^fail [0-9]* expect-focused css "#name"' "at the first invalid field" || exit 1
		kill_host_mutant tests/blitz/forms_a11y/forms.scm a11y-no-invalid "an AccessKit tree with no invalid state" '^fail [0-9]* host "expect" "invalid" "#name" "true"' "at the invalid flag" || exit 1
		# DF5, OP2: a link that opens any scheme (links.rs), and a target with a leading `-`
		# that reaches the opener (hostio/desktop.rs). The spec host records the opener's
		# arguments and starts nothing.
		kill_host_mutant tests/blitz/links/links.scm links-any-scheme "a link that opens any scheme" '^fail [0-9]* host "expect" "opened" #' "at the first refused link" || exit 1
		# LK2: a link whose href does not parse says nothing again.
		kill_host_mutant tests/blitz/links/links.scm links-unparsable-silent "an unparsable link that is not reported" '^fail 96 host "expect" "link" "link not opened: https://' "at the line of https://" || exit 1
		kill_host_mutant tests/blitz/links/links.scm open-option "an open whose target is an option" '^fail [0-9]* until 2000 expect-text css "#said" ' "at the refused open" || exit 1
		# LK1: Enter on a link takes the same way: a link that opens any scheme, and an app whose
		# key subscription does not prevent Enter's default.
		kill_host_mutant tests/blitz/links/enter.scm links-any-scheme "Enter on a link that opens any scheme" '^fail [0-9]* host "expect" "opened" #' "at the first refused link" || exit 1
		# KB1: the render law leaves out a details' `open` (`opdom.rs` `law_attr`): compared again,
		# the details spec fails at its first toggle, step 2 (the Blitz spec host checks the law
		# after every step).
		kill_host_mutant tests/parity/specs/details.scm details-open-compared "the law compares a details' open" '^fail 2 press css "#s" "Enter" # .*render law' "at the first toggle" || exit 1
		kill_mutant tests/blitz/links/enter.scm 'Html.keyboard("keydown", ["Enter"], True,' 'Html.keyboard("keydown", ["Enter"], False,' "a key subscription that does not prevent Enter" '^fail [0-9]* expect-text css "#clicks" ' "at the prevented Enter" || exit 1
		# DF7: a file input that does not show its files (host/src/blitzview.rs `set_files`),
		# killed by the golden after the picks. DF2: a bound textarea whose editor Blitz makes
		# from the text in it (`textarea_editor`): empty at its first layout.
		kill_host_mutant tests/blitz/specs/file_input.scm files-unshown "a file input that does not show its files" '^fail 11 host "expect" "pixels" ' "at the golden after the picks" || exit 1
		# DF10: a long file name not elided to the input's width (fileinput.rs `fit`), killed by
		# the same golden (the Styled input's name ends in an ellipsis).
		kill_host_mutant tests/blitz/specs/file_input.scm files-unelided "a long file name that is not elided" '^fail 11 host "expect" "pixels" ' "at the golden after the picks" || exit 1
		kill_host_mutant tests/parity/specs/textarea_mount.scm textarea-from-content "a textarea's editor made from its content" '^fail 2 expect-value ' "at the first value" || exit 1
		# DF3: router.rs `value_of` giving a range's raw `value` attribute (Blitz patch 0063
		# sanitizes it): a range with no value is "", not the middle of its bounds.
		kill_host_mutant tests/parity/specs/range.scm range-raw-value "a range's raw value attribute" '^fail 2 expect-value css "#cs" ' "at the value of a range with none" || exit 1
		# JF4: the handler modifiers dropped in the router (`Router::record`): a `|prevent` handler
		# that does not cancel the default action (the checkbox toggles, its `change` comes), a
		# `|stop` handler that is not the last on the chain (the handler around it runs).
		kill_host_mutant tests/parity/specs/mods_plain.scm modifier-prevent-dropped "a |prevent handler that does not prevent" '^fail 4 expect-text css "#changes" ' "at the change of the prevented checkbox" || exit 1
		kill_host_mutant tests/parity/specs/mods_plain.scm modifier-stop-dropped "a |stop handler that is not the last" '^fail 8 expect-text css "#outer" ' "at the handler around the stopped button" || exit 1
		# KE1: the key rule of router.rs (keys.scm, .tmp/design/keyshape.md 8.7 lines 10, 11, 4, 7).
		kill_host_mutant tests/spec/specs/keys.scm key-composing-kept "a key of a composition that reaches the handler" '^fail 22 expect-text test-id "enters" ' "at the Enter count after the composing Enter" || exit 1
		kill_host_mutant tests/spec/specs/keys.scm key-composing-window-kept "a key of a composition that reaches a window subscription" '^fail 29 expect-text test-id "window" ' "at the window's Enter count" || exit 1
		kill_host_mutant tests/spec/specs/keys.scm key-altgraph-kept "AltGraph that keeps primary and alt" '^fail 24 expect-text test-id "k" "@"' "at AltGr+Q" || exit 1
		kill_host_mutant tests/spec/specs/keys.scm key-latin-kept "a non-Latin letter under Primary that stays" '^fail 8 expect-text test-id "k" "s primary"' "at Primary and the Russian key S" || exit 1
		kill_host_mutant tests/spec/specs/keys.scm key-digit-kept "the digit row under Primary that gives the layout's character" '^fail 14 expect-text test-id "k" "1 primary"' "at Primary+1 on AZERTY" || exit 1
		# DF1: the select's host side (host/src/select.rs, router.rs, fields.rs): `value_of` giving
		# a select's `value` attribute (none on `#ev`: ""), a close by Escape that does not choose
		# the row the keys moved to, a press outside the list that the page does not get, and no
		# write-back after a choice the select's own handler refused (JF1d's rule B).
		kill_host_mutant tests/parity/specs/select.scm select-value-attribute "a select's value attribute as its value" '^fail 62 expect-value css "#ev" "r1" ' "at the value of a select with no value attribute" || exit 1
		kill_host_mutant tests/parity/specs/select.scm select-dismiss-unchosen "a close that does not choose the row the keys moved to" '^fail 46 expect-text css "#fruitm" "d" ' "at Escape after ArrowDown" || exit 1
		kill_host_mutant tests/parity/specs/select.scm select-press-kept "a press outside the list that the page does not get" '^fail 52 expect-focused css "#out" ' "at the focus of the button pressed outside" || exit 1
		kill_host_mutant tests/blitz/select/refused.scm select-no-write-back "no write-back of a refused select choice" '^fail 3 expect-value css "#keep" "a" ' "at the refused choice" || exit 1
		# XS1d: the Blitz prototypes parsed by html5ever again (host/src/blitzview.rs
		# `parser_prototype`): the misplaced-markup spec's first mount moves nodes, and the
		# checked ref walk ends the app with the fatal error that names the template.
		kill_fatal_host_mutant tests/parity/specs/misplaced.scm parser-protos "Blitz prototypes parsed by html5ever" '^\[host\] FATAL: blitz applier: template [0-9]+: ref [0-9]+ \(path \[' || exit 1
		kill_fatal_host_mutant tests/parity/specs/misplaced.scm opdom-ref-path "refs of opdom that name no node" '^\[host\] FATAL: opdom: template [0-9]+: ref [0-9]+ \(path \[' || exit 1
		# UR1: the answer mark of ui::run (host/src/ui.rs, router.rs): a keydown handler's write
		# taken as an answer, a mark never ended, a mark never begun.
		kill_host_mutant tests/blitz/m3/undo.scm undo-keydown-answers "a keydown handler's write that answers the edit" '^fail 275 expect-value css "#in" "EXT" ' "at the undo after a write from elsewhere" || exit 1
		kill_host_mutant tests/blitz/m3/undo.scm undo-no-end "an answer that does not end" '^fail 275 expect-value css "#in" "EXT" ' "at the undo after a write from elsewhere" || exit 1
		kill_host_mutant tests/blitz/m3/undo.scm undo-no-begin "no answer" '^fail 246 expect-value css "#up" "" ' "at the undo of an upper-cased edit" || exit 1
		# KB2, KB9: implicit submission and `required` (Blitz patch 0058; the same verdict on the
		# web). The app with a default button that is not disabled, a button of type button made
		# a submit button (the default one), a field that is not required, a form without
		# novalidate, a button without formnovalidate: each fails the spec where that rule is (the
		# field that is not required: the checkbox after it blocks the submit and takes the focus).
		kill_mutant tests/parity/specs/submit_enter.scm 'button("dis-go", [attr("disabled", "")])' 'button("dis-go", [])' "a default button that is not disabled" '^fail 4 expect-text css "#log" ' "at the disabled default button" || exit 1
		kill_mutant tests/parity/specs/submit_enter.scm 'button("first-x", [attr("type", "button")])' 'button("first-x", [])' "a first button that is a submit button" '^fail 20 expect-text css "#log" ' "at the first submit button" || exit 1
		kill_mutant tests/parity/specs/submit_required.scm 'field("req-name", [attr("required", "")])' 'field("req-name", [])' "a field that is not required" '^fail 3 expect-focused css "#req-name" ' "at the focus of the empty required field" || exit 1
		kill_mutant tests/parity/specs/submit_required.scm 'form("nov", [attr("novalidate", "")]' 'form("nov", []' "a form without novalidate" '^fail 31 expect-text css "#log" ' "at novalidate" || exit 1
		kill_mutant tests/parity/specs/submit_required.scm 'button("fnv-skip", [attr("formnovalidate", "")])' 'button("fnv-skip", [])' "a button without formnovalidate" '^fail 38 expect-text css "#log" ' "at formnovalidate" || exit 1
		# PS1: what a field takes of a paste follows its type (Blitz patch 0059). The number
		# field without its type (a text field: a line break is a space) and the textarea made an
		# input of no text type each fail the spec where that field is.
		kill_mutant tests/blitz/m3/paste.scm 'typed = if tag == "input" [attr("type", id)] else []' 'typed = if tag == "input" and id != "number" [attr("type", id)] else []' "a number field without its type" '^fail 73 expect-value css "#number" "12" ' "at the first paste into the number field" || exit 1
		kill_mutant tests/blitz/m3/paste.scm 'field("textarea", "ta",' 'field("input", "ta",' "an input in place of the textarea" '^fail 63 expect-value css "#ta" ' "at the first paste into the textarea" || exit 1
		# JF1d: what a field shows after an edit (host/src/fields.rs, ui.rs, engine.rs): no HOLE
		# for a false boolean hole, the caret of a refused edit at its offset in the edited text,
		# no selection from before the key after a deleted selection, a held value shown at a
		# cleared preedit, no refused edit that goes away, a handler around the field that answers.
		kill_host_mutant tests/blitz/edits/k2-refused-change-never-checked.scm bool-hole-no-ref "no HOLE for a false boolean hole" '^fail 4 expect-checked css "#b1" false ' "at the refused box" || exit 1
		kill_host_mutant tests/blitz/edits/c2-caret-refused-middle.scm refused-caret-at-offset "the caret of a refused edit at its offset in the edited text" '^fail 5 host "expect" "selection" "#no" "1" "1" ' "at the caret after the refused key" || exit 1
		kill_host_mutant tests/blitz/edits/s3-refused-delete-of-a-selection.scm refused-delete-selection-lost "no selection from before a refused delete of a selection" '^fail 7 host "expect" "selection" "#fix" "0" "2" ' "at the selection after the refused Delete" || exit 1
		kill_host_mutant tests/blitz/edits/s7-refused-delete-focused-end-of-selection-kept.scm refused-delete-selection-lost "no selection from before a refused forward delete" '^fail 6 host "expect" "selection" "#fix" "2" "3" ' "at the selection after the refused Delete" || exit 1
		kill_host_mutant tests/blitz/edits/i6-write-then-empty-preedit-then-commit.scm held-shows-at-clear "a held value shown at the cleared preedit" '^fail 5 expect-value css "#no" "ab日" ' "at the value after the commit" || exit 1
		kill_host_mutant tests/blitz/edits/a2-refused-end.scm no-refused-edit-goes "a refused edit that stays" '^fail 3 expect-value css "#no" "ab" ' "at the value after the refused key" || exit 1
		# IM2: the composition at the blur (host/src/ui.rs `commit_composition`): a blur that does
		# not commit the preedit, a commit that keeps the preedit painted.
		kill_host_mutant tests/blitz/compose/blur.scm compose-blur-kept "a blur that does not commit the preedit" '^fail 5 expect-value css "#a" "日" ' "at the value after the Tab" || exit 1
		kill_host_mutant tests/blitz/compose/blur.scm compose-preedit-kept "a commit that keeps the preedit" '^fail 7 host "expect" "composing" "#a" "false" ' "at the preedit after the Tab" || exit 1
		# IM2b: the late commit after the blur (host/src/ui.rs `late_commit`) that is not dropped.
		kill_host_mutant tests/blitz/compose/late_commit.scm compose-late-commit-kept "a late commit after the blur that is not dropped" '^fail 6 expect-value css "#b" "" ' "at the field focused by the Tab" || exit 1
		# DF6: show_modal! and close_modal! that do nothing (as before DF6): the JFP probe's spec
		# fails at the dialog's `open`; close_modal! that closes only a dialog that still has
		# `open` (TC4: the update removed it first) leaves the dialog modal and the page inert.
		kill_host_mutant tests/parity/specs/modal_jfp.scm modal-ignored "show_modal! and close_modal! that do nothing" '^fail 3 expect-count css "#j:modal" 1' "at the modal dialog" || exit 1
		kill_host_mutant tests/parity/specs/modal_dialog.scm modal-ignored "show_modal! and close_modal! that do nothing" '^fail 5 expect-count css "#d:modal" 1' "at the first modal" || exit 1
		kill_host_mutant tests/parity/specs/modal_dialog.scm modal-close-guard "close_modal! that keeps the open guard" '^fail 22 expect-count css "dialog:modal" 0' "at the close after the update removed open" || exit 1
		kill_host_mutant tests/parity/specs/file_clear.scm file-value-kept "a file input that keeps its files after value=\"\"" '^fail 6 expect-value css "#pick" "" ' "at the value after Clear" || exit 1
		kill_host_mutant tests/blitz/edits/h3-wrapper-handler.scm wrapper-answers "a handler around the field that answers its edit (rule A)" '^fail 3 expect-value css "#wrap" "abx" ' "at the kept text" || exit 1
		# KB8, KB10: radio groups by the keyboard and `autofocus` (Blitz patch 0062; the same
		# verdict on the web). The app with the disabled radio button enabled (the arrow stops at
		# it), the form's group out of its form (one group with the first: the arrow wraps to it), the
		# checked radio button unchecked (Tab stops at the first of its group), the unnamed radio
		# buttons given one name (one stop for both), the radio button alone in its group put in
		# the group `k` (the arrow moves to k1, not the page), the first autofocus field without the
		# attribute (the second takes the focus): each fails the spec where that rule is.
		kill_mutant tests/parity/specs/radio_keys.scm 'radio("k2", [attr("name", "k"), attr("disabled", "")])' 'radio("k2", [attr("name", "k")])' "a radio button that is not disabled" '^fail 55 expect-focused css "#k3"' "at the arrow past the disabled one" || exit 1
		kill_mutant tests/parity/specs/radio_keys.scm 'el("form", [attr("id", "f")],' 'el("div", [attr("id", "f")],' "a group out of its form" '^fail 16 expect-focused css "#r1"' "at the wrap of the first group, which the form's radio buttons joined" || exit 1
		kill_mutant tests/parity/specs/radio_keys.scm 'radio("h2", [attr("name", "h"), Html.bool_of("checked", |_| Bool.True)])' 'radio("h2", [attr("name", "h")])' "a group with none checked" '^fail 36 expect-focused css "#h2"' "at the checked Tab stop" || exit 1
		kill_mutant tests/parity/specs/radio_keys.scm $'radio("u1", []),\n\t\t\tradio("u2", []),' $'radio("u1", [attr("name", "u")]),\n\t\t\tradio("u2", [attr("name", "u")]),' "the unnamed radio buttons in one group" '^fail 43 expect-focused css "#u2"' "at the second unnamed radio button" || exit 1
		kill_mutant tests/parity/specs/radio_keys.scm 'radio("solo", [attr("name", "solo")])' 'radio("solo", [attr("name", "k")])' "a radio button alone in its group put in another" '^fail 67 expect-focused css "#solo"' "at the arrow on the radio button alone in its group" || exit 1
		kill_mutant tests/parity/specs/autofocus.scm 'attr("id", "t1"), attr("autofocus", "")' 'attr("id", "t1")' "a first field without autofocus" '^fail 1 expect-focused css "#t1"' "at the first focus" || exit 1
		# EV3: the pointer events of the Blitz host (host/src/pointer.rs, router.rs; ev-events.md
		# 6.3, 9): the moves of a pass delivered one by one, the last wheel turn of a pass and not
		# the sum, a finger that moves the hover chain, a checkbox's change before its input (G3),
		# a toggle's click before its change (G4), a |prevent click that toggles (G5), a label's
		# click twice (G6), the moves of a captured pointer not sent to the capturing element (G7),
		# Escape that does not end the pointer lock, a pen's events as a mouse's.
		kill_host_mutant tests/blitz/specs/pointer.scm move-not-coalesced "the moves of a pass one by one" '^fail 10 expect-text css "#inkout" ' "at the samples of the held moves" || exit 1
		kill_host_mutant tests/blitz/specs/pointer.scm wheel-last-not-summed "the last wheel turn of a pass, not the sum" '^fail 12 expect-text css "#zoomout" ' "at the summed wheel" || exit 1
		kill_host_mutant tests/spec/specs/pointer.scm hover-finger-kept "a finger that moves the hover chain" '^fail 9 expect-text css "#hov" ' "at the hover chain after the touch click" || exit 1
		kill_host_mutant tests/blitz/specs/pointer.scm change-before-input "a checkbox's change before its input" '^fail 24 expect-text css "#orderout" ' "at the order of the checkbox's handlers" || exit 1
		kill_host_mutant tests/spec/specs/pointer_values.scm click-before-change "a row's click before its checkbox's change" '^fail 2 expect-text css "#l1" ' "at the first row's log" || exit 1
		kill_host_mutant tests/spec/specs/pointer_values.scm click-prevent-ignored "a |prevent click that toggles" '^fail 11 expect-text css "#l4" ' "at the prevented row's log" || exit 1
		kill_host_mutant tests/spec/specs/pointer_values.scm label-click-twice "a label's click that reaches the handlers twice" '^fail 18 expect-text css "#l7" ' "at the label row's log" || exit 1
		kill_host_mutant tests/spec/specs/pointer.scm capture-not-retargeted "the moves of a captured pointer where the pointer is" '^fail 39 expect-text css "#dragout" ' "at the move of the captured drag" || exit 1
		kill_host_mutant tests/blitz/specs/pointer.scm lock-escape-kept "Escape that does not end the pointer lock" '^fail 20 expect-text css "#lockout" ' "at the lock's end" || exit 1
		kill_host_mutant tests/blitz/specs/pointer.scm pen-as-mouse "a pen's events with kind Mouse" '^fail 22 expect-text css "#penout" ' "at the pen's kind" || exit 1
		# WN4 M13 (lazy.rs): every row has the height of the first measured row, the measured ones too.
		# Row 500 is then not at the top of the box after `scroll_to!`.
		kill_host_mutant tests/spec/specs/lazy_heights.scm lazy-first-row-height "spacer heights from the first row only" '^fail 5 expect-rect css "#r500" ' "at row 500 after scroll_to!" || exit 1
	fi
	# SP4e: the sched specs' two goldens. The scopes app's `all!` with its first child as fast as
	# its second (results in list order: the log is the same, the trace is not), and its `all!`
	# with three children of 10 ms that log as they end, the log then made "all " and their
	# order (start order at seed 0 gives "all x,y,z", the spec's text; another seed another
	# order). A tie of
	# two `race!` children is no seed mutant: the race takes the first child in list order of
	# those done at that time (mirrors.scm with zig's two mirrors at 70 ms passes every seed).
	if [ "$host" != dvui-walk ]; then
		kill_trace_mutant tests/dvui/sched/scopes.scm 'nap!(c, 20, "x")' 'nap!(c, 10, "x")' "all! with two children of 10 ms" || exit 1
		kill_seed_mutant tests/dvui/sched/scopes.scm $'r = Task.all!(io, [|c| nap!(c, 20, "x"), |c| nap!(c, 10, "y"), |c| nap!(c, 0, "z")])?\n\tsay!(io, "all ${Str.join_with(r, ",")}")' $'_ = Task.all!(\n\t\tio,\n\t\t[\n\t\t\t|c| {\n\t\t\t\tv = nap!(c, 10, "x")?\n\t\t\t\tsay!(c, v)\n\t\t\t\tOk(v)\n\t\t\t},\n\t\t\t|c| {\n\t\t\t\tv = nap!(c, 10, "y")?\n\t\t\t\tsay!(c, v)\n\t\t\t\tOk(v)\n\t\t\t},\n\t\t\t|c| {\n\t\t\t\tv = nap!(c, 10, "z")?\n\t\t\t\tsay!(c, v)\n\t\t\t\tOk(v)\n\t\t\t},\n\t\t],\n\t)?\n\tio.write!(|m| { ..m, log: ["all ${Str.join_with(m.log, ",")}"] })' "all! children that log as they end, all at 10 ms" || exit 1
	fi
	# RT1b (BOINK_SPECS 17): the react app with one more hole in every refresh (the "+" button's
	# text a hole; tests/spec/react.roc and tests/dvui/apps/spec_react.roc alike): its verdict
	# lines stay, its record (react.react, scripts/react.sh check) kills it.
	kill_mutant tests/spec/specs/react.scm '[text("+")]' '[text_of(|_| "+")]' "one more hole call per refresh" || exit 1
fi
[ $only_mutants = 0 ] && echo "spec-$host: ${#specs[@]} of the $nspecs specs run${part:+ (part $part)}, each equal to its golden"
[ $mutant = 1 ] && echo "spec-$host: $ran of the $taken mutants run${part:+ (part $part)}, each killed"
echo "spec-$host: ok ($SECONDS s)"
