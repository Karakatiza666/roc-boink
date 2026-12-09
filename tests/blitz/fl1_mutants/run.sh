#!/usr/bin/env bash
# Every FL1 F2+F3 mutant of tests/blitz/fl1_mutants/mutant.sh, each in its own capped job (600 s), results to .tmp/mutants.txt.
cd "$(dirname "$0")/../../.."
export TMPDIR=$PWD/.tmp/tmp
: > .tmp/${MOUT:-mutants.txt}
for m in ${MUTANTS:-none view-lowers no-dev no-keep keep-reached-unguarded table-private dev-unmatched engine-no-sections roc-dev-no-arm}; do
	t0=$(date +%s)
	out=$(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS scripts/job.sh heavy --timeout 600 -- tests/blitz/fl1_mutants/mutant.sh "$m" 2>&1 | grep '^MUTANT')
	rc=$?
	echo "${out:-MUTANT $m: no result (job rc $rc)} [$(($(date +%s) - t0)) s]" >> .tmp/${MOUT:-mutants.txt}
	cp .tmp/mutant-$m.log ${EVIDENCE:-.tmp}/${MOUT%.txt}-$m.log 2>/dev/null
done
echo done >> .tmp/${MOUT:-mutants.txt}
