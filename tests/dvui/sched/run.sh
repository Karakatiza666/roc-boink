#!/bin/sh
# One app's scheduler script in the simulation host (phase 10, `zig build
# dvui-test-sched`): `run.sh EXE SCRIPT GOLDEN NAME OPT`.
#
# Seed 0 (same-time timers in start order): the whole output (driver lines and the
# task trace) must equal GOLDEN. Seeds 1 to 20 (same-time timers in a seeded
# order, DESIGN.md R5): every step must pass and the output without the trace lines
# (those starting with "  @") must equal GOLDEN's; a failing seed is printed, so
# it can be replayed with `BOINK_SIM_SEED=<seed> EXE --script SCRIPT`.
# Each run has a 60 s limit; the driver has a step limit and a turn limit.
set -u
exe=$1 script=$2 golden=$3 name=$4 opt=$5
dir=${TMPDIR:-.}/sched-$name-$opt.$$
mkdir -p "$dir" || exit 1
trap 'rm -rf "$dir"' EXIT
echo "[dvui-test-sched] $name --opt=$opt"
BOINK_SIM_SEED=0 timeout 60 "$exe" --script "$script" > "$dir/out" 2> "$dir/err"
code=$?
if [ $code -ne 0 ] || ! cmp -s "$dir/out" "$golden"; then
	echo "$name --opt=$opt seed 0: exit $code; diff against $golden:"
	diff "$golden" "$dir/out" | head -40
	cat "$dir/err" | head -20
	exit 1
fi
grep -v '^  @' "$golden" > "$dir/golden-steps"
seed=1
while [ $seed -le 20 ]; do
	BOINK_SIM_SEED=$seed timeout 60 "$exe" --script "$script" > "$dir/out" 2> "$dir/err"
	code=$?
	grep -v '^  @' "$dir/out" > "$dir/steps"
	if [ $code -ne 0 ] || ! cmp -s "$dir/steps" "$dir/golden-steps"; then
		echo "$name --opt=$opt seed $seed: exit $code (replay: BOINK_SIM_SEED=$seed $exe --script $script)"
		diff "$dir/golden-steps" "$dir/steps" | head -40
		exit 1
	fi
	seed=$((seed + 1))
done
echo "$name --opt=$opt: golden trace equal at seed 0, steps equal at seeds 1 to 20"
