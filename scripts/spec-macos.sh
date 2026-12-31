#!/usr/bin/env bash
# The macOS spec runner on Linux (docs/BOINK_SPECS.md 6.13, step M3): every spec of
# examples/macos/*/specs/*.scm (and the hidden-item specs, match.scm, slots.scm and the worker and service specs, top.scm, when_wake.scm and host_steps.scm of tests/spec/specs, which the web,
# Blitz and native runners share) goes through tests/spec/emit.roc (`--host macos --driver`: the
# canonical step lines, or the runner's verdict lines when it runs nothing), its `.boink` app
# is built for x64glibc with boink and linked with the Linux test host
# (platforms/macos/engine/linux_host.zig, its spec mode), and the verdict lines must equal the
# spec's golden (DIR/NAME.verdict, or DIR/NAME.linux.verdict where the Mac runner alone has a step;
# scripts/spec-verdict.sh). Then a mutant must fail: the
# counter's app without its +1 on counter.scm.
#
# Usage: scripts/spec-macos.sh ROC BOINK ZIG HOSTLIB [--no-mutant]
# HOSTLIB is zig-out/macos-linux/libhost.a (`zig build macos-linux`); zig build
# macos-linux-spec passes them. Work files: .tmp/spec-macos/. BLESS=1 writes the goldens.
. "$(dirname "$0")/roc-env.sh"
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 4 ] || { echo "usage: spec-macos.sh ROC BOINK ZIG HOSTLIB [--no-mutant]" >&2; exit 2; }
abs() { case $1 in /*) echo "$1" ;; */*) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; *) command -v "$1" ;; esac; }
roc=$(abs "$1") boink=$(abs "$2") zig=$(abs "$3") hostlib=$(abs "$4")
mutant=1
[ "${5:-}" = --no-mutant ] && mutant=0
[ -n "${BLESS:-}" ] && mutant=0
cd "$root" || exit 2
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
work=$root/.tmp/spec-macos
rm -rf "$work"
mkdir -p "$work/lines" "$work/out" "$work/bin"
specs=(examples/macos/*/specs/*.scm tests/spec/specs/hidden_acts.scm tests/spec/specs/hidden_tasks.scm tests/spec/specs/match.scm tests/spec/specs/await_delay.scm tests/spec/specs/slots.scm tests/spec/specs/gpu_unsupported.scm tests/spec/specs/worker.scm tests/spec/specs/worker_stop.scm tests/spec/specs/worker_stream.scm tests/spec/specs/worker_memory.scm tests/spec/specs/service.scm tests/spec/specs/service_fork.scm tests/spec/specs/service_fork_one.scm tests/spec/specs/top.scm tests/spec/specs/when_wake.scm tests/spec/specs/top_at.scm tests/spec/specs/loads.scm tests/spec/specs/host_steps.scm tests/spec/specs/not_here.scm)
# SPEC_ONLY=REGEX: only the specs whose path matches (no mutants: they need every app built).
if [ -n "${SPEC_ONLY:-}" ]; then
	mapfile -t specs < <(printf '%s\n' "${specs[@]}" | grep -E "$SPEC_ONLY")
	mutant=0
fi

"$roc" build $ROC_LOWER --output="$work/emit" tests/spec/emit.roc >"$work/emit.build" 2>&1
[ -x "$work/emit" ] || { cat "$work/emit.build" >&2; echo "spec-macos: tests/spec/emit.roc did not build" >&2; exit 1; }
"$work/emit" --host macos --driver --out "$work/lines" "${specs[@]}" || { echo "spec-macos: emit failed" >&2; exit 1; }
# emit names its files by the spec's file name, so two specs of one name (windows/specs/quit.scm and
# workers/specs/quit.scm) write the same file. Each such spec is emitted again into its own folder.
dups=" $(printf '%s\n' "${specs[@]}" | xargs -n1 basename | sort | uniq -d | tr '\n' ' ')"
for s in "${specs[@]}"; do
	case $dups in *" $(basename "$s") "*) ;; *) continue ;; esac
	key=$(echo "${s%.scm}" | tr / _)
	mkdir -p "$work/lines/one/$key"
	"$work/emit" --host macos --driver --out "$work/lines/one/$key" "$s" || { echo "spec-macos: emit failed" >&2; exit 1; }
done

# build_app DIR APP EXE: APP (a path from DIR) built for x64glibc and linked with the test host.
build_app() {
	local dir=$1 app=$2 exe=$3 log=$3.build
	rm -f "$exe" "$exe.a"
	(cd "$dir" && "$boink" build --roc="$roc" --no-cache -j1 --target=x64glibc --opt=speed --output="$exe.a" "$app") >"$log" 2>&1 &&
		"$zig" cc -target x86_64-linux-gnu -o "$exe" "$hostlib" "$exe.a" >>"$log" 2>&1
	[ -x "$exe" ] || { cat "$log" >&2; echo "spec-macos: $app did not build" >&2; return 1; }
}

# run_lines EXE LINES OUT: the verdict lines; exit 1 is a failed spec, which its golden may
# expect; more is a crash or the time limit.
run_lines() {
	timeout 60 "$1" "$2" >"$3" 2>"$3.err"
	local rc=$?
	[ $rc -le 1 ] || { cat "$3" "$3.err" >&2; echo "spec-macos: $2: the runner exited $rc" >&2; return 1; }
}

bad=0
built=" "
for s in "${specs[@]}"; do
	name=$(basename "$s" .scm)
	lines=$work/lines/$name
	got=$work/out/$name.macos
	case $dups in *" $name.scm "*)
		key=$(echo "${s%.scm}" | tr / _)
		lines=$work/lines/one/$key/$name
		got=$work/out/$key.macos
	esac
	if [ -f "$lines.refused" ]; then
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
	# A spec with steps only the Mac runner has (the layer geometry of `expect-anim`, M16) has the
	# Linux host's own golden, DIR/NAME.linux.verdict: the lines up to its failed step. Else
	# spec-verdict.sh picks the golden (DIR/NAME.macos.verdict, then DIR/NAME.verdict).
	golden=()
	[ -f "${s%.scm}.linux.verdict" ] && golden=("${s%.scm}.linux.verdict")
	if scripts/spec-verdict.sh macos "$s" "$got" "${golden[@]}"; then
		echo "spec-macos: $s ok ($(tail -1 "$got"))"
	else
		bad=1
	fi
done
# The grants example without `Grant.files` (nofiles.roc) must stop at the mount of its file
# button: the runner's line is `fatal:` and it exits 3, which no spec golden can hold.
case " ${specs[*]} " in *examples/macos/grants/*)
	if build_app "$root" examples/macos/grants/nofiles.roc "$work/bin/grants-nofiles"; then
		timeout 60 "$work/bin/grants-nofiles" "$work/lines/grants.txt" >"$work/out/grants.nofiles" 2>&1
		rc=$?
		if [ $rc = 3 ] && grep -q '^fatal: <file-button> needs Grant.files in the grants of the app$' "$work/out/grants.nofiles"; then
			echo "spec-macos: examples/macos/grants/nofiles.roc stops at the file button"
		else
			cat "$work/out/grants.nofiles" >&2
			echo "spec-macos: examples/macos/grants/nofiles.roc did not stop at the file button (exit $rc)" >&2
			bad=1
		fi
		# `boink build` finds the grants of an app by their marks (core Grant): each one must be
		# a byte run in the built program.
		app_exe=$work/bin/$(echo examples/macos/grants/app.roc | tr / _ | sed 's/\.roc$//')
		for name in sealed http files paths clipboard notifications open_urls open_files processes tcp sqlite env print microphone camera js; do
			grep -aqF "boink:core.Grant.$name.mark" "$app_exe.a" "$work/bin/grants-nofiles.a" || {
				echo "spec-macos: the grants example does not hold the mark of Grant.$name" >&2
				bad=1
			}
		done
	else
		bad=1
	fi
	;;
esac
[ $bad = 0 ] || { echo "spec-macos: FAIL" >&2; exit 1; }

if [ $mutant = 1 ]; then
	# The counter's app without its +1, in a copy of the tree's layout, must fail counter.scm.
	s=examples/macos/counter/specs/counter.scm
	app=examples/macos/counter/app.roc
	m=$work/mutant
	mkdir -p "$m/examples/macos"
	ln -s "$root/platforms" "$m/platforms"
	ln -s "$root/packages" "$m/packages"
	cp -r examples/macos/counter "$m/examples/macos/counter"
	rm -rf "$m/examples/macos/counter/.boink"
	python3 -I - "$m/examples/macos/counter/Counter.boink" <<-'PY' || exit 1
		import sys
		p = sys.argv[1]
		s = open(p).read()
		old = "count = count + 1"
		assert s.count(old) == 1, "the mutant does not apply (Counter.boink changed)"
		open(p, "w").write(s.replace(old, "count = count + 0"))
	PY
	build_app "$m" "$app" "$work/bin/mutant" || exit 1
	run_lines "$work/bin/mutant" "$work/lines/counter.txt" "$work/out/counter.mutant" || exit 1
	if scripts/spec-verdict.sh macos "$s" "$work/out/counter.mutant" 2>/dev/null; then
		echo "spec-macos: the mutant (the counter without +1) was not killed" >&2
		exit 1
	fi
	echo "spec-macos: mutant (the counter without +1) killed: $(grep -m1 -E '^(fail|error) ' "$work/out/counter.mutant" | sed 's/ # .*//')"
fi
if [ $mutant = 1 ]; then
	# The form mutant (FM6): a submit that sends the draft with no check (`Form.save!` in place of
	# `Form.submit!`), so the form submits while a required field is empty, must fail invalid.scm at
	# its `expect-pending-effects 0`.
	s=examples/macos/form/specs/invalid.scm
	app=examples/macos/form/app.roc
	m=$work/mutant-form
	mkdir -p "$m/examples/macos"
	ln -s "$root/platforms" "$m/platforms"
	ln -s "$root/packages" "$m/packages"
	cp -r examples/macos/form "$m/examples/macos/form"
	rm -rf "$m/examples/macos/form/.boink"
	python3 -I - "$m/examples/macos/form/Signup.boink" <<-'PY' || exit 1
		import sys
		p = sys.argv[1]
		s = open(p).read()
		old = "Form.submit!(w, io, spec)"
		new = 'Form.save!(w, io, |d, io2| Http.post("https://example.com/api/signup").json({ name: d.name, email: d.email, plan: d.plan, agree: d.agree }).send!(io2, Http.empty))'
		assert s.count(old) == 1, "the mutant does not apply (Signup.boink changed)"
		open(p, "w").write(s.replace(old, new))
	PY
	build_app "$m" "$app" "$work/bin/mutant-form" || exit 1
	run_lines "$work/bin/mutant-form" "$work/lines/invalid.txt" "$work/out/invalid.mutant" || exit 1
	if scripts/spec-verdict.sh macos "$s" "$work/out/invalid.mutant" 2>/dev/null; then
		echo "spec-macos: the form mutant (a submit with no check) was not killed" >&2
		exit 1
	fi
	grep -Eq '^fail [0-9]+ expect-pending-effects 0' "$work/out/invalid.mutant" || { echo "spec-macos: the form mutant failed at the wrong step" >&2; exit 1; }
	echo "spec-macos: form mutant (a submit with a required field empty) killed: $(grep -m1 -E '^(fail|error) ' "$work/out/invalid.mutant" | sed 's/ # .*//')"
fi
if [ $mutant = 1 ]; then
	# The Linux fallback mutant (MAA2): the test host whose table model's `animatedChange` always
	# falls through to `noteNumberOfRowsChanged` (BOINK_LINUX_MUTANT=fallback, the Swift bug of MA1)
	# must fail fade-rows.scm at its first `expect-appkit insertAnimated 1 1`: the model's branch is
	# reached, and a Mac that falls through fails the same step.
	s=examples/macos/fade_rows/specs/fade-rows.scm
	exe=$work/bin/$(echo examples/macos/fade_rows/app.roc | tr / _ | sed 's/\.roc$//')
	BOINK_LINUX_MUTANT=fallback run_lines "$exe" "$work/lines/fade-rows.txt" "$work/out/fade-rows.mutant" || exit 1
	if ! grep -Eq '^fail [0-9]+ expect-appkit insertAnimated 1 1' "$work/out/fade-rows.mutant"; then
		sed 's/^/  /' "$work/out/fade-rows.mutant" | head -20 >&2
		echo "spec-macos: the Linux fallback mutant was not killed at expect-appkit insertAnimated 1 1" >&2
		exit 1
	fi
	echo "spec-macos: Linux fallback mutant killed: $(grep -m1 '^fail ' "$work/out/fade-rows.mutant" | sed 's/ # .*//')"
fi
if [ $mutant = 1 ]; then
	# The loop mutant (K5): a `play:` that ignores Reduce Motion (BOINK_LINUX_MUTANT=play-reduce, the
	# Swift line `(play-reduce-mutant)`) must fail pulse.scm where `Loading` has its own state.
	exe=$work/bin/$(echo examples/macos/pulse/app.roc | tr / _ | sed 's/\.roc$//')
	BOINK_LINUX_MUTANT=play-reduce run_lines "$exe" "$work/lines/pulse.txt" "$work/out/pulse.play-reduce" || exit 1
	if ! grep -Eq '^fail [0-9]+ expect-anim text "Loading" "opacity=1"' "$work/out/pulse.play-reduce"; then
		sed 's/^/  /' "$work/out/pulse.play-reduce" | head -20 >&2
		echo "spec-macos: the play-reduce mutant (K5) was not killed at expect-anim text \"Loading\" \"opacity=1\"" >&2
		exit 1
	fi
	echo "spec-macos: mutant play-reduce (K5) killed: $(grep -m1 '^fail ' "$work/out/pulse.play-reduce" | sed 's/ # .*//')"
fi
if [ $mutant = 1 ]; then
	# The menu-keys mutant (MS-M2): a key that no `shortcut` takes runs no menu item
	# (BOINK_LINUX_MUTANT=menu-keys). keys.scm of examples/macos/menus must fail at its first check.
	exe=$work/bin/$(echo examples/macos/menus/app.roc | tr / _ | sed 's/\.roc$//')
	BOINK_LINUX_MUTANT=menu-keys run_lines "$exe" "$work/lines/keys.txt" "$work/out/keys.menu-keys" || exit 1
	if ! grep -Eq '^fail 2 expect-visible text "3 notes, by Date"' "$work/out/keys.menu-keys"; then
		sed 's/^/  /' "$work/out/keys.menu-keys" | head -20 >&2
		echo "spec-macos: the menu-keys mutant (MS-M2) was not killed at expect-visible text \"3 notes, by Date\"" >&2
		exit 1
	fi
	echo "spec-macos: mutant menu-keys (MS-M2) killed: $(grep -m1 '^fail ' "$work/out/keys.menu-keys" | sed 's/ # .*//')"
fi
if [ $mutant = 1 ]; then
	# The lazy-rows mutant (WN, M11): the table of a lazy list has a row for each row mounted, not for
	# each place (`numberOfRows` is `len`; BOINK_LINUX_MUTANT=lazy-rows). The contacts spec's
	# `expect-rows` must fail, at its first one.
	exe=$work/bin/$(echo examples/macos/contacts/app.roc | tr / _ | sed 's/\.roc$//')
	BOINK_LINUX_MUTANT=lazy-rows run_lines "$exe" "$work/lines/search-select.txt" "$work/out/search-select.lazy-rows" || exit 1
	if ! grep -Eq '^fail [0-9]+ expect-rows css "list" 10000' "$work/out/search-select.lazy-rows"; then
		sed 's/^/  /' "$work/out/search-select.lazy-rows" | head -20 >&2
		echo "spec-macos: the lazy-rows mutant (M11) was not killed at expect-rows css \"list\" 10000" >&2
		exit 1
	fi
	echo "spec-macos: mutant lazy-rows (M11) killed: $(grep -m1 '^fail ' "$work/out/search-select.lazy-rows" | sed 's/ # .*//')"
fi
if [ $mutant = 1 ]; then
	# The pointer mutants (EV7), in the test host: `click-before-action` (the elements around a control get
	# its click before the control's change: G4) and `capture-ignored` (a captured pointer's moves and end go
	# to the element under the step, not the capturing one: G7) must each fail pointer.scm.
	s=examples/macos/pointer/specs/pointer.scm
	exe=$work/bin/$(echo examples/macos/pointer/app.roc | tr / _ | sed 's/\.roc$//')
	for m in click-before-action capture-ignored; do
		BOINK_LINUX_MUTANT=$m run_lines "$exe" "$work/lines/pointer.txt" "$work/out/pointer.$m" || exit 1
		if scripts/spec-verdict.sh macos "$s" "$work/out/pointer.$m" 2>/dev/null; then
			echo "spec-macos: the pointer mutant $m was not killed" >&2
			exit 1
		fi
		echo "spec-macos: pointer mutant $m killed: $(grep -m1 -E '^fail ' "$work/out/pointer.$m")"
	done
fi
if [ $mutant = 1 ]; then
	# The router and form mutants (RT6, FM11), in the test host, each must fail its spec:
	# `route-dropped` (the host's own Back, Forward and push reach no engine: a route change is
	# lost), `focus-last` (a failed submit focuses the last invalid field, not the first) and
	# `blur-silent` (a field that stops editing sends no `blur`, so it is never touched), and the
	# input method mutant (MC-S9) `preedit-input` (a preedit sends `input`, so the model has it) and
	# the recovery sheet mutant (MC-S10) `lost-silent` (a removed composing field loses its text), and
	# the table mutants `sort-column` (MC-S18: a header click reports the column after it) and
	# `places-unsorted` (MC-S19: `selectionchange` gives the places from the last).
	for pair in route-dropped:nav:history focus-last:form:invalid blur-silent:form:invalid preedit-input:controls:ime lost-silent:controls:ime sort-column:table:sort places-unsorted:table:select; do
		m=${pair%%:*} rest=${pair#*:}
		app=examples/macos/${rest%%:*}/app.roc name=${rest#*:}
		s=examples/macos/${rest%%:*}/specs/$name.scm
		exe=$work/bin/$(echo "$app" | tr / _ | sed 's/\.roc$//')
		BOINK_LINUX_MUTANT=$m run_lines "$exe" "$work/lines/$name.txt" "$work/out/$name.$m" || exit 1
		if scripts/spec-verdict.sh macos "$s" "$work/out/$name.$m" 2>/dev/null; then
			echo "spec-macos: the mutant $m was not killed" >&2
			exit 1
		fi
		echo "spec-macos: mutant $m killed: $(grep -m1 -E '^fail ' "$work/out/$name.$m" | sed 's/ # .*//')"
	done
fi
echo "spec-macos: ok"
