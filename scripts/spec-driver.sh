#!/usr/bin/env bash
# The gates of the desktop and DVUI spec drivers (docs/BOINK_SPECS.md 6.2, step SP3; the DVUI
# walk, runner dvui-walk: 6.4, SP3c): every
# spec (examples/*/specs/*.scm, tests/spec/specs/*.scm, tests/dvui/specs/*.scm,
# tests/dvui/scripts/*.scm, tests/desktop/specs/*.scm and tests/parity/specs/*.scm) goes through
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
# DVUI drivers (`(hosts dvui dvui-walk)` or `(hosts dvui-walk)`: the desktop skips them).
#
# Usage: scripts/spec-driver.sh desktop ROC ZIG [--no-mutant]
#        scripts/spec-driver.sh dvui|dvui-walk ROC ZIG HOST [--no-mutant]
# desktop: the spec host comes from `scripts/desktop.sh spec-host` (cargo feature `spec`).
# dvui: HOST is the spec host object (`main_spec.zig`; zig build spec-dvui passes it);
# dvui-walk: HOST is the walk spec host library (`main_walk_spec.zig` on DVUI's testing
# backend; zig build spec-dvui-walk -Ddvui passes it). Each app is linked with it (`zig cc`).
# Each run has 60 s at most (the walk 120 s). The DVUI drivers build and run every spec at
# --opt speed and dev, the walk also with the variants of VARIANTS (below; docs/BOINK_SPECS.md
# 6.8). Work files: .tmp/spec-HOST/. BLESS=1 writes the goldens from this runner's lines, with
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
specs=(examples/*/specs/*.scm tests/spec/specs/*.scm tests/dvui/specs/*.scm tests/dvui/scripts/*.scm tests/desktop/specs/*.scm tests/parity/specs/*.scm)
# SPECS="A.scm B.scm": only these (a quick run while working on them; no mutant).
if [ -n "${SPECS:-}" ]; then
	read -r -a specs <<<"$SPECS"
	mutant=0
fi

# Emit writes DIR/NAME.txt per spec: two specs of one file name would share their lines.
dup=$(for s in "${specs[@]}"; do basename "$s"; done | sort | uniq -d)
[ -z "$dup" ] || { echo "spec-$host: two specs have the file name $dup (the lines and goldens are by name): rename one" >&2; exit 2; }

# The step lines of every spec for this runner.
"$roc" build --output="$work/emit" tests/spec/emit.roc >"$work/emit.build" 2>&1
[ -x "$work/emit" ] || { cat "$work/emit.build" >&2; echo "spec-$host: tests/spec/emit.roc did not build" >&2; exit 1; }
"$work/emit" --host "$host" --driver --out "$work/lines" "${specs[@]}" || { echo "spec-$host: emit failed" >&2; exit 1; }

pf=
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
		# An html app on the desktop platform linked with the spec host (spec.roc's inputs).
		(cd "$dir" && "$roc" build --opt="$opt" --replace-dep ./platforms/web/main.roc "$pf" --output="$exe" "$src") >"$log" 2>&1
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

# run_lines EXE LINES OUT [ENV...]: the verdict lines; exit 1 is a failed spec, which its
# golden may expect; more is a crash, the time limit or an end that is not clean.
run_lines() {
	local exe=$1 lines=$2 out=$3 flag=
	shift 3
	[ "$host" = desktop ] && flag=--boink-check
	env "$@" timeout $limit "$exe" --boink-spec "$lines" $flag >"$out" 2>"$out.err"
	local rc=$?
	[ $rc -le 1 ] || { cat "$out" "$out.err" >&2; echo "spec-$host: $lines: the runner exited $rc" >&2; return 1; }
}

# The runs of each spec: every --opt level of OPTS, then the variants of VARIANTS. The DVUI
# drivers run each spec at --opt speed and dev, as the old dvui-test-engine and dvui-test-walk
# ran the tests/dvui scripts (SP4b); the desktop at dev.
opts="dev"
[ "$host" = desktop ] || opts="speed dev"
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
	name=$(basename "$s" .scm)
	lines=$work/lines/$name
	got=$work/out/$name.$host.$opt$(echo "${vars:+.$vars}${app:+.$(basename "$app" .roc)}" | tr ' =/' '_-_')
	what=$s
	[ "$opts" = dev ] || what="$what --opt=$opt"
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
		run_lines "$exe" "$lines.txt" "$got" $vars || { bad=1; return; }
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
		run_spec "$s" "$opt" "" ""
		name=$(basename "$s" .scm)
		[ -f "$work/lines/$name.txt" ] || continue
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
	lines=$work/lines/$name.txt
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
	build_app "$m" "$app" "$work/bin/mutant-$name" || return 1
	out=$work/out/$name.mutant
	run_lines "$work/bin/mutant-$name" "$lines" "$out" || return 1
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
			grep -m1 -E '^(fail|error) ' "$work/out/$(basename "$spec" .scm).mutant" | grep -q "^fail [0-9]* $check " ||
				{ echo "spec-$host: the mutant ($what) was not killed at $check" >&2; exit 1; }
		done 3<scripts/spec-parity-mutants.txt
	fi
fi
echo "spec-$host: ok"
