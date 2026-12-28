#!/usr/bin/env bash
# Record and play of a tape: tests/spec/specs/tape.scm in a browser, then the tape that it saved
# (.tmp/tape.tape) in a native program (tests/spec/tape_replay.roc), a damaged copy of it, which
# the program must refuse, and the parser of the browser hook on damaged tapes.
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
if [ -s .tmp/tape.tape ]; then
	"$roc" tests/spec/tape_replay.roc -- .tmp/tape.tape 600 || fail "the native replay differs"
	# The hash of the first turn (byte 20 of the turn) changed: the program must say so.
	python3 -I -c 'import sys; b = bytearray(open(sys.argv[1], "rb").read()); b[int.from_bytes(b[8:12], "little") + 20] ^= 1; open(sys.argv[2], "wb").write(b)' .tmp/tape.tape .tmp/tape-bad.tape
	! "$roc" tests/spec/tape_replay.roc -- .tmp/tape-bad.tape 600 2> /dev/null || fail "the native replay took a changed tape"
	head -c 1000 .tmp/tape.tape > .tmp/tape-bad.tape
	! "$roc" tests/spec/tape_replay.roc -- .tmp/tape-bad.tape 600 2> /dev/null || fail "the native replay took a cut tape"
else
	fail "no tape was saved"
fi
node tests/spec/specs/tape_parse.test.mjs || fail "the parser test failed"
node --test tests/spec/specs/gpu_ids.test.mjs || fail "the GPU numbers do not follow the order of the calls"
[ $bad = 0 ] && echo "tape: ok" || echo "tape: FAIL" >&2
exit $bad
