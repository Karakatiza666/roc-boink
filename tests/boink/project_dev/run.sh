#!/usr/bin/env bash
# `boink dev` of a project of many apps (web-tooling 3.4.2, WT-M2): one dev server, each app under
# its base, events per app, the project's server behind it. check.py has the cases; project.sh
# writes the project. The dev server listens on 8941.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it from the repo root).
set -u
boink=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
roc=$2 work=$3
case $roc in */*) roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc") ;; esac
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../.." && pwd)
rm -rf "$work"; mkdir -p "$work"
work=$(cd "$work" && pwd)
. "$here/project.sh"
make_project "$work/proj" "$repo"
exec python3 -I "$here/check.py" "$boink" "$roc" "$work/proj"
