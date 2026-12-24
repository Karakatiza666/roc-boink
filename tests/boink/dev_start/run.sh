#!/usr/bin/env bash
# The start of `boink dev` on the web: the time from the start to the URL line on stderr (not to
# the first build), 5 starts of examples/todomvc_l3, the median under 300 ms.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root; the
# work dir is four levels deep with the app copy in it).
set -u
boink=$1 roc=$2 work=$3
here=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work/todomvc"
# The copy is four levels deep: each relative path of its header gets ../../.
sed 's#"\.\./#"../../../#g' examples/todomvc_l3/app.roc >"$work/todomvc/app.roc"
exec python3 -I "$here/time.py" "$boink" "$roc" "$work"
