#!/usr/bin/env bash
# Tests of `shpc lsp` (docs/SHPC_DESIGN.md 12.2). Usage: tests/lsp/run.sh <shpc> [<roc>]
#
#   <shpc>    the shpc to test: the server is `<shpc> lsp`, and its save check runs `<shpc> check`
#   <roc>     roc for the save check; without it the report and unblocked checks are skipped
#
# tests/lsp/client.py drives the server: the messages.txt and report.txt goldens through
# it, completion, definition and hover against tests/shpc/features and m2, broken buffers,
# debounce, diagnostics across files (an edit of a component shows in its users), and a
# completion during a save check. It runs twice: with the worker (the
# parser in a child process, the default) and --in-process, the second without the
# broken-buffer sweep (an in-process hang would hang the server; the worker guards it).
# Every wait of the client has a time limit, and so does the whole run.
# Run from the repo root. Writes only under .tmp/lsp-test/.
set -u
abs() { case $1 in /*) echo "$1" ;; *) echo "$(cd "$(dirname "$1")" && pwd)/$(basename "$1")" ;; esac; }
shpc=$(abs "$1")
server=$shpc
roc=${2:+$(abs "$2")}
root=$(cd "$(dirname "$0")/../.." && pwd)
cd "$root" || exit 2
mkdir -p .tmp/lsp-test .tmp/tmp
export TMPDIR=$root/.tmp/tmp SHPC=$shpc
: > .tmp/lsp-test/server.log
fail=0
roc_args=()
[ -n "$roc" ] && roc_args=(--roc "$roc")
echo "== shpc lsp (worker)"
timeout 1200 python3 tests/lsp/client.py "${roc_args[@]}" -- "$server" lsp || fail=1
echo "== shpc lsp --in-process"
timeout 600 python3 tests/lsp/client.py --only messages,complete,define,hover,debounce,crossfile -- "$server" lsp --in-process || fail=1
exit $fail
