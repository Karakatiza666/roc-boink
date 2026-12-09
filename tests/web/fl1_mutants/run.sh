#!/usr/bin/env bash
# Every FL1 F4 mutant of tests/web/fl1_mutants/mutant.sh, by batch, each in its own capped job
# (600 s). A batch starts with its unmutated `none-*`, which must pass. Results go to
# $OUT/<batch>.txt (default .tmp/web-mutants/), with each mutant's log beside it and its
# witness hash; a mutant whose witness equals its batch's `none` is reported as equivalent,
# not killed. Usage: run.sh [BATCH...] (default: size l3 keep devkeep migrate).
cd "$(dirname "$0")/../../.."
export TMPDIR=$PWD/.tmp/tmp
out=${OUT:-.tmp/web-mutants}
mkdir -p "$out"
declare -A batch=(
	[size]="none-size tpl-render"
	[l3]="none-l3 ops-ignored"
	[keep]="none-keep keep-in-release keep-read-release"
	[devkeep]="none-devkeep web-no-keep"
	[migrate]="none-migrate migrate-build-roc"
)
for b in ${*:-size l3 keep devkeep migrate}; do
	f=$out/$b.txt
	: > "$f"
	base=
	for m in ${batch[$b]}; do
		t0=$(date +%s)
		res=$(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS scripts/job.sh medium --timeout 600 --peak -- tests/web/fl1_mutants/mutant.sh "$m" 2>&1)
		rc=$?
		line=$(grep '^MUTANT' <<< "$res")
		wit=$(grep '^WITNESS' <<< "$res" | awk '{ print $4 }')
		peak=$(grep -o 'memory.peak [0-9]* B' <<< "$res")
		case $m in none-*) base=$wit ;; *) [ -n "$wit" ] && [ "$wit" = "$base" ] && line="$line; EQUIVALENT (witness = none's)" ;; esac
		echo "${line:-MUTANT $m: no result (job rc $rc)} [$(($(date +%s) - t0)) s, $peak] witness ${wit:-none}" >> "$f"
		cp ".tmp/mutant-web-$m.log" "$out/$b-$m.log" 2>/dev/null
		printf '%s\n' "$res" > "$out/$b-$m.job"
	done
	echo done >> "$f"
done
