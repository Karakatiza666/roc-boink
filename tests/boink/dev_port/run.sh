#!/usr/bin/env bash
# The port of `boink dev` on the web: without `--port` a busy 8788 gives the next free port,
# which serves; a busy port of `--port=N` is an error (ports.py).
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root; the
# work dir is four levels deep with the app in it).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/app"
# The build of this app fails fast: the server starts before it.
printf 'app [Model, main] {\n\tpf: platform "../../../../platforms/web/main.roc",\n}\n\nmain = {}\n' >"$work/app/app.roc"
exec python3 -I "$here/ports.py" "$boink" "$roc" "$work/app"
