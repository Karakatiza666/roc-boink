#!/usr/bin/env bash
# tutorial/basics/15-testing in one block (docs/SCRIPT_MODULE_DESIGN.md 12, PU2): `init!` of the
# `<script>` is public, and the expect in the same block names `view` bare.
# `boink test` of a copy runs it. Usage: run.sh <boink> <roc> <work dir>
. "$(dirname "$0")/../../../scripts/roc-env.sh"
set -u
boink=$1 roc=$2 work=$3
case=$(cd "$(dirname "$0")" && pwd)
rm -rf "$work"
mkdir -p "$work"
cp "$case/Page.boink" "$case/app.roc" "$work/"
out=$(cd "$work" && timeout 300 "$boink" test --roc="$roc" app.roc 2>&1)
if printf '%s\n' "$out" | grep -q '^All ([0-9]*) tests passed'; then echo "PASS boink test"; else echo "FAIL boink test"; printf '%s\n' "$out" | tail -30; exit 1; fi
# The expect of Page.boink is in the run: a change that breaks it fails.
sed -i 's#<main><button>1</button></main>"#<main><button>2</button></main>"#' "$work/Page.boink"
out=$(cd "$work" && timeout 300 "$boink" test --roc="$roc" app.roc 2>&1)
if printf '%s\n' "$out" | grep -q '1 failed'; then echo "PASS boink test runs the expect of Page.boink"; else echo "FAIL the expect of Page.boink did not run"; printf '%s\n' "$out" | tail -30; exit 1; fi
