#!/usr/bin/env bash
# The gates of the desktop and DVUI spec drivers (docs/BOINK_SPECS.md 6.2, step SP3): every
# spec (examples/*/specs/*.scm, tests/spec/specs/*.scm, tests/dvui/specs/*.scm) goes through
# tests/spec/emit.roc (`--host HOST --driver`: the canonical step lines, or the runner's verdict lines when it runs
# nothing), each spec's app of the runner's vocabulary is built on the spec host and runs the
# lines (`--boink-spec`), and the verdict lines must equal the spec's golden (DIR/NAME.verdict,
# or DIR/NAME.HOST.verdict while HOST refuses the spec), the golden of the native and web
# runners: scripts/spec-verdict.sh compares up to each line's ` # ` (BOINK_SPECS 3.4).
# Then a mutant must fail the compare: the counter's app without its +1 (its first spec).
#
# The specs of tests/dvui/specs/ have a dvui app only (the html runners refuse them).
#
# Usage: scripts/spec-driver.sh desktop ROC ZIG [--no-mutant]
#        scripts/spec-driver.sh dvui ROC ZIG HOST_OBJ [--no-mutant]
# desktop: the spec host comes from `scripts/desktop.sh spec-host` (cargo feature `spec`).
# dvui: HOST_OBJ is the spec host object (`main_spec.zig`; zig build spec-dvui passes it);
# each app is linked with it (`zig cc`). Each app runs 60 s at most. Work files:
# .tmp/spec-HOST/. BLESS=1 writes the goldens from this runner's lines, with no mutant.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
host=${1:-}
case $host in desktop | dvui) ;; *) echo "usage: spec-driver.sh desktop|dvui ROC ZIG [HOST_OBJ] [--no-mutant]" >&2; exit 2 ;; esac
[ $# -ge 3 ] || { echo "usage: spec-driver.sh desktop|dvui ROC ZIG [HOST_OBJ] [--no-mutant]" >&2; exit 2; }
abs() { case $1 in /*) echo "$1" ;; */*) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) command -v "$1" ;; esac; }
roc=$(abs "$2") zig=$(abs "$3")
shift 3
host_obj=
if [ "$host" = dvui ]; then
	[ $# -ge 1 ] || { echo "spec-driver: dvui needs the spec host object" >&2; exit 2; }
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
specs=(examples/*/specs/*.scm tests/spec/specs/*.scm tests/dvui/specs/*.scm)

# The step lines of every spec for this runner.
"$roc" build --output="$work/emit" tests/spec/emit.roc >"$work/emit.build" 2>&1
[ -x "$work/emit" ] || { cat "$work/emit.build" >&2; echo "spec-$host: tests/spec/emit.roc did not build" >&2; exit 1; }
"$work/emit" --host "$host" --driver --out "$work/lines" "${specs[@]}" || { echo "spec-$host: emit failed" >&2; exit 1; }

pf=
if [ "$host" = desktop ]; then
	pf=$(scripts/desktop.sh spec-host) || { echo "spec-desktop: the spec host did not build" >&2; exit 1; }
	pf=./${pf#"$root"/}
fi

# build_app DIR SRC EXE: SRC (a path from DIR) built on the spec host into EXE.
build_app() {
	local dir=$1 src=$2 exe=$3 log=$3.build
	rm -f "$exe" "$exe.a"
	if [ "$host" = desktop ]; then
		# An html app on the desktop platform linked with the spec host (spec.roc's inputs).
		(cd "$dir" && "$roc" build --opt=dev --replace-dep ./platforms/web/main.roc "$pf" --output="$exe" "$src") >"$log" 2>&1
	else
		(cd "$dir" && "$roc" build --opt=dev --target=x64glibc --output="$exe.a" "$src") >"$log" 2>&1 &&
			"$zig" cc -o "$exe" "$host_obj" "$exe.a" >>"$log" 2>&1
	fi
	[ -x "$exe" ] || { cat "$log" >&2; echo "spec-$host: $src did not build" >&2; return 1; }
}

# run_lines EXE LINES OUT: the verdict lines; exit 1 is a failed spec, which its golden may
# expect; more is a crash, the time limit or an end that is not clean.
run_lines() {
	local flag=
	[ "$host" = desktop ] && flag=--boink-check
	timeout 60 "$1" --boink-spec "$2" $flag >"$3" 2>"$3.err"
	local rc=$?
	[ $rc -le 1 ] || { cat "$3" "$3.err" >&2; echo "spec-$host: $2: the runner exited $rc" >&2; return 1; }
}

bad=0
built=" "
for s in "${specs[@]}"; do
	name=$(basename "$s" .scm)
	lines=$work/lines/$name
	got=$work/out/$name.$host
	if [ -f "$lines.refused" ]; then
		# The runner runs nothing of the spec: its verdict lines come from Emit.driver.
		cp "$lines.refused" "$got"
	else
		app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines.txt" | head -1)
		exe=$work/bin/$(echo "$app" | tr / _ | sed 's/\.roc$//')
		case $built in *" $app "*) ;; *)
			build_app "$root" "$app" "$exe" || { bad=1; continue; }
			built="$built$app "
		esac
		run_lines "$exe" "$lines.txt" "$got" || { bad=1; continue; }
	fi
	if scripts/spec-verdict.sh "$host" "$s" "$got"; then
		echo "spec-$host: $s ok ($(tail -1 "$got"))"
	else
		bad=1
	fi
done
[ $bad = 0 ] || { echo "spec-$host: FAIL" >&2; exit 1; }

if [ $mutant = 1 ]; then
	# The counter's app without its +1, in a copy of the tree's layout (the packages and
	# platforms linked), must fail the counter spec.
	s=examples/counter/specs/counter.scm
	lines=$work/lines/counter.txt
	app=$(sed -n 's/^app "\([^"]*\)" .*/\1/p' "$lines" | head -1)
	m=$work/mutant
	mkdir -p "$m/$(dirname "$app")"
	ln -s "$root/platforms" "$m/platforms"
	ln -s "$root/packages" "$m/packages"
	[ -e "$m/examples/counter/specs" ] || { mkdir -p "$m/examples/counter" && ln -s "$root/examples/counter/specs" "$m/examples/counter/specs"; }
	python3 -I - "$app" "$m/$app" <<-'PY' || exit 1
		import sys
		src, dst = sys.argv[1:]
		s = open(src).read()
		old = "count: m.count + 1"
		assert s.count(old) == 1, "the mutant does not apply (" + src + " changed)"
		open(dst, "w").write(s.replace(old, "count: m.count + 0"))
	PY
	build_app "$m" "$app" "$work/bin/mutant" || exit 1
	run_lines "$work/bin/mutant" "$lines" "$work/out/counter.mutant" || exit 1
	if scripts/spec-verdict.sh "$host" "$s" "$work/out/counter.mutant" 2>/dev/null; then
		echo "spec-$host: the mutant (the counter without +1) was not killed" >&2
		exit 1
	fi
	echo "spec-$host: mutant (the counter without +1) killed: $(grep -m1 -E '^(fail|error) ' "$work/out/counter.mutant" | sed 's/ # .*//')"
fi
echo "spec-$host: ok"
