#!/usr/bin/env bash
# The results line of a step of scripts/ci.sh that ran (no real step runs): a copy of ci.sh in
# .tmp/ci-step-notes-test/tree, with a fake scripts/job.sh, runs `--only boink-build` with
# JOB_TIER=medium. The fake job prints the line of $FAKE_LOG and exits 0.
#   - A pass whose log has "skipped (not passed): ..." carries it in its note; with
#     RELEASE_GATE=1 the step fails (strip-js-test of test-node without Playwright prints it).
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
echo "[step-notes-test] $([ $fails -eq 0 ] && echo pass || echo "fail: $fails")"
[ $fails -eq 0 ]
