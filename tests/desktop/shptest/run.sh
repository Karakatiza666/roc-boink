#!/bin/sh
# The app-facing runner itself (`--shp-test`, docs/desktop/TESTING.md), on the search
# example built with the headless host: `run.sh SEARCH_EXE`. Run by `zig build
# desktop-test-sched` after the search app's scheduler script.
#
# - examples/desktop/search.test.txt at seeds 0 to 20, with a JSON report (checked with
#   python3) and its golden examples/desktop/search.test.expected: exit 0.
# - route.txt: a real-mode test with `route` answered by the host (no server): exit 0.
# - Failing scripts (exit 1) whose messages must name the problem: an ambiguous selector
#   (ambiguous.txt), a typo with its nearest match (miss.txt, misstext.txt), a model
#   mismatch (model.txt), a window step in the headless build (window.txt).
# - Batch 3C: --shp-monkey (300 random events after the search test, seeds 0 to 3, the same
#   driver lines in every seed): exit 0.
# - Usage errors: exit 2.
# Every run has a time limit (the runner's --shp-timeout and timeout(1)).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
EXE=$1
DIR=$ROOT/.tmp/shptest.$$
mkdir -p "$DIR" "$ROOT/.tmp/tmp"
export TMPDIR="$ROOT/.tmp/tmp"
trap 'rm -rf "$DIR"' EXIT
fails=0
bad() {
	echo "[shp-test] FAIL: $*"
	fails=$((fails + 1))
}

# run NAME WANT_CODE ARGS...: the runner's output in $DIR/NAME.out
run() {
	name=$1 want=$2
	shift 2
	timeout 300 "$EXE" "$@" --shp-timeout 60 > "$DIR/$name.out" 2> "$DIR/$name.err"
	code=$?
	if [ $code -ne "$want" ]; then
		bad "$name: exit code $code, expected $want"
		tail -15 "$DIR/$name.out"
		head -10 "$DIR/$name.err"
		return 1
	fi
	return 0
}

# has NAME TEXT: the output contains TEXT (a fixed string)
has() {
	if ! grep -qF -- "$2" "$DIR/$1.out"; then
		bad "$1: the output lacks: $2"
		tail -8 "$DIR/$1.out"
	fi
}

cd "$ROOT"
if run search 0 --shp-test examples/desktop/search.test.txt --shp-seeds 0..20 --shp-golden examples/desktop/search.test.expected --shp-report "$DIR/report.json"; then
	if python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
f = d["files"][0]
assert d["passed"] and d["runs"] == 21 and f["status"] == "pass" and f["golden"] == "equal", d
assert len(f["runs"]) == 21 and all(r["status"] == "pass" for r in f["runs"])
assert all(s["status"] == "ok" for s in f["runs"][0]["steps"]) and len(f["runs"][0]["steps"]) > 20' "$DIR/report.json"; then
		echo "[shp-test] search.test.txt: $(tail -1 "$DIR/search.out")"
	else
		bad "search: the JSON report is not as expected"
	fi
fi
run route 0 --shp-test "$HERE/route.txt" && echo "[shp-test] route.txt (real mode, routed): $(tail -1 "$DIR/route.out")"
run ambiguous 1 --shp-test "$HERE/ambiguous.txt" && has ambiguous '2 elements match text_input with a "input" handler; add @n to pick one:' && has ambiguous '@0: text_input#query'
run miss 1 --shp-test "$HERE/miss.txt" && has miss 'nearest: #query'
run misstext 1 --shp-test "$HERE/misstext.txt" && has misstext 'nearest: text "Stop"'
run model 1 --shp-test "$HERE/model.txt" && has model 'model does not contain "query: "nope""' && has model 'other_hits: [], query: "" }'
run window 1 --shp-test "$HERE/window.txt" && has window 'run it with the window build'
# Two files, one failing: exit 1 and a summary line; a report for both.
run two 1 --shp-test "$HERE/route.txt" "$HERE/model.txt" --shp-report "$DIR/two.json" && has two '2 file(s), 1 failed'
run monkey 0 --shp-test examples/desktop/search.test.txt --shp-monkey 7 300 --shp-seeds 0..3 && has monkey 'monkey 7 300' && has monkey '  monkey 299: ' && echo "[shp-test] --shp-monkey 7 300 after search.test.txt, seeds 0 to 3: $(tail -1 "$DIR/monkey.out")"
run monkeyzero 2 --shp-test "$HERE/route.txt" --shp-monkey 1 0
run unknown 2 --shp-tset "$HERE/route.txt" && echo "[shp-test] an unknown --shp- flag: exit 2"
run noseeds 2 --shp-test "$HERE/route.txt" --shp-seeds 5..2
run help 0 --shp-help && has help '--shp-test FILE...'

if [ $fails -ne 0 ]; then
	echo "[shp-test] $fails failure(s)"
	exit 1
fi
echo "[shp-test] all passed: the search test at seeds 0 to 20 with golden and report, a routed real-mode test, 5 failing scripts with their messages, monkey mode, usage errors"
