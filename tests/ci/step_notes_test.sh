#!/usr/bin/env bash
# The results line of a step of scripts/ci.sh that ran (no real step runs): a copy of ci.sh in
# .tmp/ci-step-notes-test/tree, with a fake scripts/job.sh, runs `--only boink-build` with
# JOB_TIER=medium. The fake job sleeps $FAKE_WAIT seconds (as a wait for a slot), prints the
# lines of $FAKE_LOG and exits 0.
#   - A pass whose log has "skipped (not passed): ..." carries it in its note; with
#     RELEASE_GATE=1 the step fails (strip-js-test of test-node without Playwright prints it).
#   - CT1: the line of the step shows its jobs' own time, "(ran N s)", the sum of the
#     "[job] ran N s" lines of its log, beside the time with the wait.
# Every call has a 30 s time limit. Run from anywhere: bash tests/ci/step_notes_test.sh
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
W=$ROOT/.tmp/ci-step-notes-test
T=$W/tree
rm -rf "$T"
mkdir -p "$T/scripts" "$W/home"
cp "$ROOT/scripts/ci.sh" "$ROOT/scripts/roc-env.sh" "$T/scripts/"
cat > "$T/scripts/job.sh" << 'EOF'
#!/usr/bin/env bash
# The fake job of tests/ci/step_notes_test.sh: job.sh TIER --timeout N [--peak] -- CMD...
sleep "${FAKE_WAIT:-0}"
printf '%s\n' "${FAKE_LOG:-}"
exit 0
EOF
chmod +x "$T/scripts/job.sh"
# No cargo, so ci.sh does not look for the Blitz SDK's steps, which the copy does not have.
nocargo_path=$(printf '%s' "$PATH" | tr ':' '\n' | while read -r d; do [ -x "$d/cargo" ] || printf '%s:' "$d"; done)
fails=0
# check NAME WANT-EXIT WANT-TEXT ENV-ARGS...: the copy of ci.sh with `env ENV-ARGS`.
check() {
	local name=$1 want=$2 text=$3 got out
	shift 3
	out=$(env -u RELEASE_GATE HOME="$W/home" PATH="${nocargo_path%:}" JOB_TIER=medium "$@" timeout 30 "$T/scripts/ci.sh" --results "$W/results.tsv" --only boink-build 2>&1)
	got=$?
	if [ "$got" -ne "$want" ]; then
		echo "[step-notes-test] FAIL: $name: exit $got, want $want; output: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	elif ! printf '%s\n' "$out" | grep -qF -- "$text"; then
		echo "[step-notes-test] FAIL: $name: no \"$text\" in: $(printf '%s' "$out" | tail -n 3)"
		fails=$((fails + 1))
	else
		echo "[step-notes-test] ok: $name"
	fi
}
part="strip-js-comments.test: skipped (not passed): the Babel oracle case"
check "a pass" 0 "[ci] all steps passed" FAKE_LOG="ok"
check "a pass with RELEASE_GATE=1" 0 "[ci] all steps passed" FAKE_LOG="ok" RELEASE_GATE=1
check "a skipped part is in the note" 0 "skipped (not passed): the Babel oracle case" FAKE_LOG="$part"
check "RELEASE_GATE=1 fails on a skipped part" 1 "skipped (not passed): the Babel oracle case (RELEASE_GATE=1)" FAKE_LOG="$part" RELEASE_GATE=1
ran="[job] ran 1 s (CLOCK_MONOTONIC, the slot wait excluded)"
out=$(env -u RELEASE_GATE HOME="$W/home" PATH="${nocargo_path%:}" JOB_TIER=medium FAKE_LOG="ok" timeout 30 "$T/scripts/ci.sh" --results "$W/results.tsv" --only boink-build 2>&1)
if printf '%s\n' "$out" | grep -q '^\[ci\] boink-build .* pass .*(ran'; then
	echo "[step-notes-test] FAIL: no job line, no own time: $(printf '%s' "$out" | grep boink-build)"
	fails=$((fails + 1))
else
	echo "[step-notes-test] ok: no job line, no own time"
fi
check "the own time beside the time with the wait" 0 "s (ran 1s)" FAKE_LOG="$ran" FAKE_WAIT=2
check "the own times of two jobs add up" 0 "(ran 3s)" FAKE_LOG="$ran
[job] ran 2 s (CLOCK_MONOTONIC, the slot wait excluded)"
# The time with the wait: the 2 s of the fake wait, at least.
env -u RELEASE_GATE HOME="$W/home" PATH="${nocargo_path%:}" JOB_TIER=medium FAKE_LOG="$ran" FAKE_WAIT=2 timeout 30 "$T/scripts/ci.sh" --results "$W/results.tsv" --only boink-build > /dev/null 2>&1
secs=$(awk -F'\t' '$1 == "boink-build" { print $3 }' "$W/results.tsv")
if [ "${secs:-0}" -ge 2 ]; then
	echo "[step-notes-test] ok: the results file keeps the time with the wait ($secs s)"
else
	echo "[step-notes-test] FAIL: the results file has $secs s, not the time with the wait (2 s at least)"
	fails=$((fails + 1))
fi
echo "[step-notes-test] $([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
