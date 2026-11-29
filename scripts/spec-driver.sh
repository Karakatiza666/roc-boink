#!/usr/bin/env bash
# The gates of the desktop and DVUI spec drivers (docs/BOINK_SPECS.md 6.2, step SP3; the DVUI
# walk, runner dvui-walk: 6.4, SP3c): every
# spec (examples/*/specs/*.scm, tests/spec/specs/*.scm, tests/dvui/specs/*.scm,
# tests/dvui/scripts/*.scm, tests/desktop/*/*.scm and tests/parity/specs/*.scm) goes through
# tests/spec/emit.roc (`--host HOST --driver`: the canonical step lines, or the runner's verdict lines when it runs
# nothing), each spec's app of the runner's vocabulary is built on the spec host and runs the
# lines (`--boink-spec`), and the verdict lines must equal the spec's golden (DIR/NAME.verdict,
# or DIR/NAME.HOST.verdict while HOST refuses the spec), the golden of the native and web
# runners: scripts/spec-verdict.sh compares up to each line's ` # ` (BOINK_SPECS 3.4).
# Then mutants must fail the compare: the counter's app without its +1, the timers app with
# a timer of 5 s (`kill_mutant`); on the walk also the walk spec's app with its key handler
# logging another key (tests/dvui/specs/walk.scm); on the desktop also one app mutant for each
# family of the typed parity checks (BOINK_SPECS 6.5), each killed at its typed check.
#
# The specs of tests/dvui/specs/ run on the desktop and DVUI drivers only, those of
# tests/desktop/specs/ on the desktop (the native and web gates do not take them), those of
# tests/parity/specs/ on the web and desktop runners (their `(hosts web desktop)`: the DVUI
# drivers skip them; SP4a), those of tests/dvui/scripts/ (the DVUI app scripts, SP4b) on the
# DVUI drivers (`(hosts dvui dvui-walk)` or `(hosts dvui-walk)`: the desktop skips them), those
# of tests/desktop/DIR/ (the desktop harness suites, SP4c, `(hosts desktop)`) on the desktop,
# their apps on the desktop platform (`--replace-dep` of platforms/desktop/main.roc; an app
# that exposes `ops` with the spec host's ops flavor, a .boink directory built by boink).
#
# Usage: scripts/spec-driver.sh desktop ROC ZIG [--no-mutant]
#        scripts/spec-driver.sh dvui|dvui-walk ROC ZIG HOST [--no-mutant]
# desktop: the spec host comes from `scripts/desktop.sh spec-host` (cargo feature `spec`).
# dvui: HOST is the spec host object (`main_spec.zig`; zig build spec-dvui passes it);
# dvui-walk: HOST is the walk spec host library (`main_walk_spec.zig` on DVUI's testing
# backend; zig build spec-dvui-walk -Ddvui passes it). Each app is linked with it (`zig cc`).
# Each run has 60 s at most (the walk 120 s). The DVUI drivers build and run every spec at
# --opt speed and dev, the walk also with the variants of VARIANTS (below; docs/BOINK_SPECS.md
# 6.8); the desktop at dev, tests/desktop's specs at speed (opts_of). Work files:
# .tmp/spec-HOST/ (the lines and outputs of a spec under lines/DIR and out/DIR). BLESS=1 writes the goldens from this runner's lines, with
# no mutant. SPECS="A.scm ..." runs only those specs.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
host=${1:-}
case $host in desktop | dvui | dvui-walk) ;; *) echo "usage: spec-driver.sh desktop|dvui|dvui-walk ROC ZIG [HOST] [--no-mutant]" >&2; exit 2 ;; esac
[ $# -ge 3 ] || { echo "usage: spec-driver.sh desktop|dvui|dvui-walk ROC ZIG [HOST] [--no-mutant]" >&2; exit 2; }
abs() { case $1 in /*) echo "$1" ;; */*) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) command -v "$1" ;; esac; }
roc=$(abs "$2") zig=$(abs "$3")
shift 3
host_obj=
if [ "$host" != desktop ]; then
	[ $# -ge 1 ] || { echo "spec-driver: $host needs the spec host (object or library)" >&2; exit 2; }
	host_obj=$(abs "$1")
	shift
fi
mutant=1
[ "${1:-}" = --no-mutant ] && mutant=0
[ -n "${BLESS:-}" ] && mutant=0
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
work=$root/.tmp/spec-$host
rm -rf "$work"
mkdir -p "$work/lines" "$work/out" "$work/bin"
specs=(examples/*/specs/*.scm tests/spec/specs/*.scm tests/dvui/specs/*.scm tests/dvui/scripts/*.scm tests/desktop/*/*.scm tests/parity/specs/*.scm)
# SPECS="A.scm B.scm": only these (a quick run while working on them; no mutant).
if [ -n "${SPECS:-}" ]; then
	read -r -a specs <<<"$SPECS"
	mutant=0
fi

# The step lines of every spec for this runner. Emit writes OUT/NAME.txt per spec, so each
# spec directory has its own OUT (lines/DIR with / as _): specs of one file name in two
# directories (tests/desktop/m2/counter.scm, tests/desktop/m3/counter.scm) keep their lines
# apart. key SPEC: that path of SPEC's lines and outputs without the extension.
key() { local d; d=$(dirname "$1"); echo "${d//\//_}/$(basename "$1" .scm)"; }
"$roc" build --output="$work/emit" tests/spec/emit.roc >"$work/emit.build" 2>&1
[ -x "$work/emit" ] || { cat "$work/emit.build" >&2; echo "spec-$host: tests/spec/emit.roc did not build" >&2; exit 1; }
for d in $(for s in "${specs[@]}"; do dirname "$s"; done | sort -u); do
	group=()
	for s in "${specs[@]}"; do [ "$(dirname "$s")" = "$d" ] && group+=("$s"); done
	mkdir -p "$work/lines/${d//\//_}" "$work/out/${d//\//_}"
	"$work/emit" --host "$host" --driver --out "$work/lines/${d//\//_}" "${group[@]}" || { echo "spec-$host: emit failed" >&2; exit 1; }
done

pf= pf_ops= boink=
if [ "$host" = desktop ]; then
	pf=$(scripts/desktop.sh spec-host) || { echo "spec-desktop: the spec host did not build" >&2; exit 1; }
	pf=./${pf#"$root"/}
fi

# build_app DIR SRC EXE [OPT]: SRC (a path from DIR) built on the spec host into EXE (--opt=OPT,
# default dev).
build_app() {
	local dir=$1 src=$2 exe=$3 opt=${4:-dev} log=$3.build
	rm -f "$exe" "$exe.a"
	if [ "$host" = desktop ]; then
		# An html app linked with the spec host (spec.roc's inputs): a web app (the parity
		# and spec apps) or a desktop one (tests/desktop, examples/desktop; SP4c), by the
		# platform its header names.
		# An app that exposes `ops` links the spec host's `ops` flavor (spec_ops.roc), and an
		# app in a directory of .boink templates is built by boink (as scripts/desktop.sh
		# build does with the plain host).
		local dep=./platforms/web/main.roc with=$pf cmd=("$roc" build --opt="$opt")
		grep -q 'platform "[./]*platforms/desktop/main\.roc"' "$dir/$src" && dep=./platforms/desktop/main.roc
		if grep -qE '^app \[([^]]*[ ,])?ops[],]' "$dir/$src"; then
			[ -n "$pf_ops" ] || pf_ops=$(scripts/desktop.sh spec-ops) || { echo "spec-desktop: the spec host's ops flavor was not made" >&2; return 1; }
			with=$pf_ops
		fi
		if compgen -G "$dir/$(dirname "$src")/*.boink" >/dev/null; then
			[ -n "$boink" ] || boink=$(scripts/desktop.sh boink-bin) || { echo "spec-desktop: no boink" >&2; return 1; }
			cmd=("$boink" build --roc="$roc" --opt="$opt")
		fi
		(cd "$dir" && "${cmd[@]}" --replace-dep "$dep" "$with" --output="$exe" "$src") >"$log" 2>&1
	else
		(cd "$dir" && "$roc" build --opt="$opt" --target=x64glibc --output="$exe.a" "$src") >"$log" 2>&1 &&
			"$zig" cc -o "$exe" "$host_obj" "$exe.a" -lm >>"$log" 2>&1
	fi
	[ -x "$exe" ] || { cat "$log" >&2; echo "spec-$host: $src did not build" >&2; return 1; }
}

# The time limit of one run: the walk's frames take longer (the old dvui-test-walk gave a
# script 120 s).
limit=60
[ "$host" = dvui-walk ] && limit=120

# run_lines EXE SPEC LINES OUT [ENV...]: the verdict lines; exit 1 is a failed spec, which its
# golden may expect; more is a crash, the time limit or an end that is not clean. The desktop
# driver gets the spec's path (BOINK_SPEC_SOURCE): its `allocs` lines key the limits of
# tests/desktop/alloc_limits.txt by it, as the harness did by the script's path.
run_lines() {
	local exe=$1 spec=$2 lines=$3 out=$4 flag=
	shift 4
	[ "$host" = desktop ] && flag=--boink-check
	env BOINK_SPEC_SOURCE="$spec" "$@" timeout $limit "$exe" --boink-spec "$lines" $flag >"$out" 2>"$out.err"
	local rc=$?
	[ $rc -le 1 ] || { cat "$out" "$out.err" >&2; echo "spec-$host: $lines: the runner exited $rc" >&2; return 1; }
}

# The runs of each spec: every --opt level of OPTS, then the variants of VARIANTS. The DVUI
# drivers run each spec at --opt speed and dev, as the old dvui-test-engine and dvui-test-walk
# ran the tests/dvui scripts (SP4b); the desktop at dev, but the specs of tests/desktop/ at
# speed, as scripts/desktop.sh built their apps for the harness suites (`roc build`'s
# default; SP4c): their `allocs` lines check limits measured on that build
# (tests/desktop/alloc_limits.txt), which a dev build exceeds.
opts="speed dev"
opts_of() { # SPEC: its --opt levels on this runner
	if [ "$host" != desktop ]; then echo "speed dev"; else case $1 in tests/desktop/*) echo speed ;; *) echo dev ;; esac; fi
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

# run_spec SPEC OPT ENV APP: one run of SPEC (ENV and APP as in VARIANTS) and its compare.
bad=0
built=" "
run_spec() {
	local s=$1 opt=$2 vars=$3 app=$4 name lines got exe what
	name=$(key "$s")
	lines=$work/lines/$name
	got=$work/out/$name.$host.$opt$(echo "${vars:+.$vars}${app:+.$(basename "$app" .roc)}" | tr ' =/' '_-_')
	what=$s
	[ "$host" = desktop ] || what="$what --opt=$opt"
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
		# shellcheck disable=SC2086 # ENV is a list of NAME=VALUE words.
		run_lines "$exe" "$s" "$lines.txt" "$got" $vars || { bad=1; return; }
	fi
	if scripts/spec-verdict.sh "$host" "$s" "$got"; then
		echo "spec-$host: $what ok ($(tail -1 "$got"))"
	else
		echo "spec-$host: $what FAILED" >&2
		bad=1
	fi
}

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
[ $bad = 0 ] || { echo "spec-$host: FAIL" >&2; exit 1; }

# mutant SPEC OLD NEW WHAT: the spec's app of this runner with OLD made NEW (once), in a
# copy of the tree's layout (the packages and platforms linked), must fail the spec.
kill_mutant() {
	local s=$1 old=$2 new=$3 what=$4 name lines app m out
	name=$(basename "$s" .scm)
	lines=$work/lines/$(key "$s").txt
	app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines" | head -1)
	m=$work/mutant-$name
	rm -rf "$m"
	mkdir -p "$m/$(dirname "$app")"
	# The app's own files beside it (an imported stylesheet, its modules).
	for f in "$(dirname "$app")"/*; do [ "$f" = "$app" ] || ln -s "$root/$f" "$m/$f"; done
	ln -s "$root/platforms" "$m/platforms"
	ln -s "$root/packages" "$m/packages"
	python3 -I - "$app" "$m/$app" "$old" "$new" <<-'PY' || return 1
		import sys
		src, dst, old, new = sys.argv[1:]
		s = open(src).read()
		assert s.count(old) == 1, "the mutant does not apply (" + src + " changed)"
		open(dst, "w").write(s.replace(old, new))
	PY
	# At the spec's first --opt level (the build its golden and limits are for).
	set -- $(opts_of "$s")
	build_app "$m" "$app" "$work/bin/mutant-$name" "$1" || return 1
	out=$work/out/$(key "$s").mutant
	run_lines "$work/bin/mutant-$name" "$s" "$lines" "$out" || return 1
	if scripts/spec-verdict.sh "$host" "$s" "$out" 2>/dev/null; then
		echo "spec-$host: the mutant ($what) was not killed" >&2
		return 1
	fi
	echo "spec-$host: mutant ($what) killed: $(grep -m1 -E '^(fail|error) ' "$out" | sed 's/ # .*//')"
}

if [ $mutant = 1 ]; then
	# The counter without its +1 (SP3), and the timers app with a timer of 5 s, not 500 ms
	# (SP3b: `advance` moves the simulation's clock, the seed starts it).
	kill_mutant examples/counter/specs/counter.scm "count: m.count + 1" "count: m.count + 0" "the counter without +1" || exit 1
	kill_mutant tests/spec/specs/timers.scm "ctx.after!(500," "ctx.after!(5000," "the timer of 5 s" || exit 1
	# SP3c: the walk's keys (a key handler that logs another key).
	if [ "$host" = dvui-walk ]; then
		kill_mutant tests/dvui/specs/walk.scm 'log: "key ${e.key}"' 'log: "key ${e.key}?"' "the key handler logging another key" || exit 1
	fi
	# SP3e: the typed parity checks, one app mutant per family, each killed at its typed check
	# (scripts/spec-web.sh kills the same mutants on the web runner).
	if [ "$host" = desktop ]; then
		while IFS='|' read -r -u 3 spec old new check what; do
			case $spec in '#'* | '') continue ;; esac
			kill_mutant "$spec" "$old" "$new" "$what" || exit 1
			grep -m1 -E '^(fail|error) ' "$work/out/$(key "$spec").mutant" | grep -q "^fail [0-9]* $check " ||
				{ echo "spec-$host: the mutant ($what) was not killed at $check" >&2; exit 1; }
		done 3<scripts/spec-parity-mutants.txt
		# SP4c: the two mutants of examples/desktop/todos.roc that scripts/desktop.sh's sets and
		# allocs ran against tests/desktop/m3/todos.txt. A `left` that copies the list first
		# (one more allocation per update) fails on its allocation limits; a toggle under
		# `[].done` that also changes the todo's key fails the engine's debug check.
		kill_mutant tests/desktop/m3/todos.scm 'left = |m| m.todos.keep_if' 'left = |m| m.todos.map(|t| t).keep_if' "one more copy per update" || exit 1
		grep -m1 -E '^(fail|error) ' "$work/out/$(key tests/desktop/m3/todos.scm).mutant" | grep -q '^fail [0-9]* host "allocs" ' ||
			{ echo "spec-$host: the mutant (one more copy per update) was not killed at an allocs line" >&2; exit 1; }
		kill_mutant tests/desktop/m3/todos.scm '{ ..t, done: v == "true" }).writes("[].done")' '{ ..t, done: v == "true", id: "${t.id}x" }).writes("[].done")' "a toggle under [].done that changes a key" || exit 1
		grep -m1 -E '^(fail|error) ' "$work/out/$(key tests/desktop/m3/todos.scm).mutant" | grep -q 'broken promise: item label' ||
			{ echo "spec-$host: the mutant (a toggle under [].done that changes a key) was not killed by the item label check" >&2; exit 1; }
	fi
fi
echo "spec-$host: ok"
