#!/usr/bin/env bash
# The tests of the `core.Worker` job pool and the per-thread guard of the Blitz host, as binaries:
# `scripts/blitz.sh jobs-tests` runs them here, the x64mingw job of blitz-targets.yml on Windows.
#
#   tests/blitz/jobs/run.sh DIR     DIR holds boink-sched-tests and blitz-host-tests (.exe on Windows)
#
# Each test below runs in a process of its own and prints `[blitz-jobs] ok NAME` or
# `[blitz-jobs] FAIL NAME`; a name that runs no test fails. Then every test of boink-sched
# (`ok sched-unit`). The last line is `[blitz-jobs] 18 runs, N failed`; exit 1 when one failed.
set -uo pipefail
dir=${1:?usage: run.sh DIR}
ext=
[ -f "$dir/boink-sched-tests.exe" ] && ext=.exe
sched=$dir/boink-sched-tests$ext host=$dir/blitz-host-tests$ext
chmod +x "$sched" "$host" 2> /dev/null
runs=0 failed=0

bad() { # name exit output
	failed=$((failed + 1))
	echo "[blitz-jobs] FAIL $1 (exit $2)"
	printf '%s\n' "$3" | tail -30 | sed 's/^/    /'
}
one() { # exe test
	local out code=0
	runs=$((runs + 1))
	out=$(timeout 120 "$1" --exact "$2" --test-threads=1 2>&1) || code=$?
	if [ $code -eq 0 ] && printf '%s\n' "$out" | grep -q 'test result: ok\. 1 passed'; then
		echo "[blitz-jobs] ok ${2##*::}"
	else
		bad "${2##*::}" "$code" "$out"
	fi
}

one "$host" jobs::tests::a_job_gives_its_result
one "$host" jobs::tests::a_timeout_stops_a_pure_loop
one "$host" jobs::tests::a_cancel_stops_a_pure_loop
one "$host" jobs::tests::a_stack_overflow_loses_only_that_job
one "$host" jobs::tests::a_stop_at_an_allocation
one "$host" jobs::tests::a_job_answer_moves_with_no_copy
one "$host" jobs::tests::a_crash_and_a_missing_name_lose_their_job
one "$host" jobs::tests::a_service_keeps_its_state_and_answers_in_order
one "$host" jobs::tests::a_crash_loses_a_service_and_a_failed_start_opens_none
one "$host" jobs::tests::a_port_is_behind_once_and_a_close_stops_a_step
one "$host" jobs::tests::a_fork_gives_its_results_in_chunk_order
one "$host" jobs::tests::a_fork_on_lanes_keeps_chunk_order_with_any_limit
one "$host" jobs::tests::a_shuffled_fork_gives_the_same_answer
one "$host" jobs::tests::lanes_run_forks_of_two_services_and_a_job
one "$host" jobs::tests::a_service_runs_its_fork_when_every_lane_is_busy
one "$sched" sched::tests::guard_is_per_thread
one "$sched" sched::tests::interrupt_stops_a_pure_loop

runs=$((runs + 1))
code=0
out=$(timeout 300 "$sched" 2>&1) || code=$?
if [ $code -eq 0 ] && printf '%s\n' "$out" | grep -q 'test result: ok\. [1-9]'; then
	echo "[blitz-jobs] ok sched-unit ($(printf '%s\n' "$out" | sed -n 's/^test result: ok\. \([0-9]*\) passed.*/\1/p') tests)"
else
	bad sched-unit "$code" "$out"
fi

echo "[blitz-jobs] $runs runs, $failed failed"
[ $failed -eq 0 ]
