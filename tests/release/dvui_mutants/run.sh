#!/usr/bin/env bash
# The REL3 R2 mutants of tests/release/dvui_mutants/mutant.sh in one batch, each in its own
# capped job (600 s). The batch starts with `none`, which must pass; a mutant counts as killed
# only then. Results go to $OUT/mutants.txt (default .tmp/dvui-mutants/), each mutant's job
# output and logs beside it. Usage: run.sh DIST [MUTANT...] (DIST: a release made by
# scripts/release.sh, after `scripts/release-dvui.sh build` and `zig build boink`).
cd "$(dirname "$0")/../../.." || exit 2
export TMPDIR=$PWD/.tmp/tmp
dist=$(cd "${1:?DIST}" && pwd) || exit 2
shift
out=${OUT:-.tmp/dvui-mutants}
mkdir -p "$out"
f=$out/mutants.txt
: > "$f"
for m in none ${@:-no-headless-host no-headless-roc no-target-file no-target-license no-licenses no-ak-crate core-by-path headless-ignored no-gpu-lib no-target-notice gpu-not-picked unit-no-second-run unit-marker-stays unit-no-lib unit-any-url unit-errors-go-on}; do
	t0=$(date +%s)
	res=$(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS scripts/job.sh heavy --timeout 600 --peak -- tests/release/dvui_mutants/mutant.sh "$m" "$dist" 2>&1)
	rc=$?
	line=$(grep '^MUTANT' <<< "$res")
	wit=$(grep '^WITNESS' <<< "$res" | awk '{ print $3 }')
	peak=$(grep -o 'memory.peak [0-9]* B' <<< "$res")
	echo "${line:-MUTANT $m: no result (job rc $rc)} [$(($(date +%s) - t0)) s, $peak] bundle ${wit:-none}" >> "$f"
	printf '%s\n' "$res" > "$out/$m.job"
	for l in release check; do cp ".tmp/dvui-mutant/$m/$l.log" "$out/$m.$l.log" 2> /dev/null; done
	if [ "$m" = none ] && ! grep -q '^MUTANT none: pass' <<< "$res"; then
		echo "none did not pass: no mutant counts" >> "$f"
		break
	fi
done
cat "$f"
