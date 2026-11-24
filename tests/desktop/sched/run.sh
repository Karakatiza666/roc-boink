#!/bin/sh
# One app's task script on the desktop host (milestone M1, `scripts/desktop.sh test`):
# `run.sh EXE SCRIPT GOLDEN NAME DVUI_GOLDEN`. A port of tests/dvui/sched/run.sh.
#
# Seed 0 (same-time timers in start order): the whole output (driver lines and the task
# trace) must equal GOLDEN. Seeds 1 to 20 (same-time timers in a seeded order, DESIGN.md
# R5): every step must pass and the output without the trace lines ("  @...") must equal
# GOLDEN's. Parity with the DVUI platform: GOLDEN and DVUI_GOLDEN (the frozen suite's)
# agree on the steps that ran, every trace line and the end line; only the step texts
# (html selectors), the mount line and the per-step counts (DVUI counts hole calls and
# tree ops, this host ops) may differ. Each run has a 60 s limit; the driver has a step
# limit and a turn limit.
set -u
exe=$1 script=$2 golden=$3 name=$4 dvui=$5
dir=${TMPDIR:-.}/desktop-sched-$name.$$
mkdir -p "$dir" || exit 1
trap 'rm -rf "$dir"' EXIT
norm() { grep -v '^mount: ' "$1" | sed -e 's/^\(ok [0-9]*\): .*/\1/'; }
norm "$golden" > "$dir/a"
norm "$dvui" > "$dir/b"
if ! cmp -s "$dir/a" "$dir/b"; then
	echo "$name: $golden differs from the DVUI suite's $dvui (beyond step texts and counts):"
	diff "$dir/b" "$dir/a" | head -40
	exit 1
fi
BOINK_SIM_SEED=0 timeout 60 "$exe" --script "$script" > "$dir/out" 2> "$dir/err"
code=$?
if [ $code -ne 0 ] || ! cmp -s "$dir/out" "$golden"; then
	echo "$name seed 0: exit $code; diff against $golden:"
	diff "$golden" "$dir/out" | head -40
	head -20 "$dir/err"
	exit 1
fi
grep -v '^  @' "$golden" > "$dir/golden-steps"
seed=1
while [ $seed -le 20 ]; do
	BOINK_SIM_SEED=$seed timeout 60 "$exe" --script "$script" > "$dir/out" 2> "$dir/err"
	code=$?
	grep -v '^  @' "$dir/out" > "$dir/steps"
	if [ $code -ne 0 ] || ! cmp -s "$dir/steps" "$dir/golden-steps"; then
		echo "$name seed $seed: exit $code (replay: BOINK_SIM_SEED=$seed $exe --script $script)"
		diff "$dir/golden-steps" "$dir/steps" | head -40
		exit 1
	fi
	seed=$((seed + 1))
done
echo "$name: golden trace equal at seed 0 and to the DVUI suite's, steps equal at seeds 1 to 20"
