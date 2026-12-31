#!/usr/bin/env bash
# Tests of `boink lsp` (docs/TEMPLATES_DESIGN.md 12.2). Usage: tests/lsp/run.sh [--part K/N] <boink> [<roc>]
#
#   --part K/N  one of N parts (the ci steps boink-lsp-1 to -3, zig build boink-lsp-test-1 to -3):
#              part K runs the broken-buffer sweep on every Nth template, from the Kth; part 1
#              also runs every other check. Without it, all of them run
#   <boink>    the boink to test: the server is `<boink> lsp`, and its save check runs `<boink> check`
#   <roc>     roc for the save check; without it the report and unblocked checks are skipped
#
# tests/lsp/client.py drives the server: a file a plugin claims (PL1b), the messages.txt and report.txt goldens through
# it, completion, definition and hover against tests/boink/features and m2, broken buffers,
# debounce (the editors' 150 ms), diagnostics across files (an edit of a component shows in
# its users), and a completion during a save check. It runs twice: with the worker (the
# parser in a child process, the default) and --in-process, the second without the
# broken-buffer sweep (an in-process hang would hang the server; the worker guards it).
# Every wait of the client has a time limit, and so does the whole run.
# Run from the repo root. Writes only under .tmp/lsp-test/.
set -u
part=1/1
if [ "${1-}" = --part ]; then
	part=$2
	shift 2
fi
case $part in
[1-9]/[1-9]) ;;
*) echo "run.sh: --part $part: want K/N" >&2; exit 2 ;;
esac
abs() { case $1 in /*) echo "$1" ;; *) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; esac; }
boink=$(abs "$1")
server=$boink
roc=${2:+$(abs "$2")}
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 2
mkdir -p .tmp/lsp-test .tmp/tmp
export TMPDIR=$root/.tmp/tmp BOINK=$boink
: > .tmp/lsp-test/server.log
fail=0
roc_args=()
[ -n "$roc" ] && roc_args=(--roc "$roc")
if [ "${part%/*}" = 1 ]; then
	echo "== boink lsp (worker), part $part"
	timeout 520 python3 tests/lsp/client.py "${roc_args[@]}" --part "$part" -- "$server" lsp || fail=1
	echo "== boink lsp --in-process"
	timeout 60 python3 tests/lsp/client.py --only messages,complete,effect,define,hover,loads,debounce,crossfile,imports -- "$server" lsp --in-process || fail=1
else
	echo "== boink lsp (worker), part $part: the broken-buffer sweep"
	timeout 520 python3 tests/lsp/client.py --only broken --part "$part" -- "$server" lsp || fail=1
fi
exit $fail
