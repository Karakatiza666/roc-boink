#!/usr/bin/env bash
# Record and play of a tape: tests/spec/specs/tape.scm, tape_early.scm and tape_wake.scm in a browser,
# then the tape of the first (.tmp/tape.tape) in a native program (tests/spec/tape_replay.roc), a damaged copy of it, which
# the program must refuse, and the readers of core and of the browser hook on tests/unit/tapes.
#   scripts/tape.sh <roc> <opt> <port>     from the repo root after `zig build host boink`
set -u
. "$(dirname "$0")/roc-env.sh"
cd "$(dirname "$0")/.." || exit 2
[ $# -ge 3 ] || { echo "usage: scripts/tape.sh <roc> <opt> <port>" >&2; exit 2; }
roc=$1 opt=$2 port=$3
pw=$PWD/tools/playwright/node_modules
export PATH="$pw/.bin:$PATH" PLAYWRIGHT_BROWSERS_PATH="$PWD/tools/ms-playwright"
bad=0
fail() { echo "tape: $*" >&2; bad=1; }
mkdir -p .tmp build/tape
rm -f .tmp/tape.tape build/tape/tape.wasm
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/tape.roc build/tape/tape.wasm > .tmp/tape.build 2>&1 && [ -s build/tape/tape.wasm ] || { cat .tmp/tape.build >&2; echo "tape: the app did not build" >&2; exit 1; }
scripts/spec-web.sh "$roc" "$opt" "$port" --serve-dir build/tape tests/spec/specs/tape.scm || fail "the spec failed"
# A game that sends to the network: the recording and the replay wake its task at other times.
scripts/roc-build-app.sh "$roc" "$opt" tests/spec/tape_send.roc build/tape/tape_send.wasm > .tmp/tape.build 2>&1 && [ -s build/tape/tape_send.wasm ] || { cat .tmp/tape.build >&2; echo "tape: the app that sends did not build" >&2; exit 1; }
for s in tape_early tape_wake; do
	scripts/spec-web.sh "$roc" "$opt" "$port" --serve-dir build/tape "tests/spec/specs/$s.scm" || fail "the spec $s failed"
done
if [ -s .tmp/tape.tape ]; then
	"$roc" tests/spec/tape_replay.roc -- .tmp/tape.tape 600 || fail "the native replay differs"
	# The hash of the last turn (before the end record: 131 and the count 600 in 2 bytes) changed: the
	# program must say so.
	python3 -I -c 'import sys; b = bytearray(open(sys.argv[1], "rb").read()); assert b[-3] == 131; b[-4] ^= 1; open(sys.argv[2], "wb").write(b)' .tmp/tape.tape .tmp/tape-bad.tape
	! "$roc" tests/spec/tape_replay.roc -- .tmp/tape-bad.tape 600 2> /dev/null || fail "the native replay took a changed tape"
	head -c 1000 .tmp/tape.tape > .tmp/tape-bad.tape
	! "$roc" tests/spec/tape_replay.roc -- .tmp/tape-bad.tape 600 2> /dev/null || fail "the native replay took a cut tape"
else
	fail "no tape was saved"
fi
python3 -I tests/unit/tapes/make.py --check || fail "the shared tapes differ"
node tests/unit/tapes/read.mjs || fail "the browser hook does not read the shared tapes"
node tests/unit/tapes/record.mjs || fail "the browser hook does not read what the recorder writes"
node tests/unit/tapes/order.mjs || fail "two tasks that change places stop a replay"
node tests/unit/tapes/code.mjs || fail "the code of a tape is not that of the game"
"$roc" tests/unit/tapes/read.roc -- tests/unit/tapes/*.tape || fail "core Tape does not read the shared tapes"
node --test tests/spec/specs/gpu_ids.test.mjs || fail "the GPU numbers do not follow the order of the calls"
node --test tests/spec/specs/asset_news.test.mjs || fail "a task did not get the changed files"
[ $bad = 0 ] && echo "tape: ok" || echo "tape: FAIL" >&2
exit $bad
