#!/usr/bin/env bash
# The FL1 F6 mutants of tests/release/stages_mutants/mutant.sh in one batch, each in its own
# capped job (600 s). The batch starts with `none`, which must pass. Results go to
# $OUT/stages.txt (default .tmp/stages-mutants/), with each mutant's job output beside it and
# its witness hash; a mutant whose witness equals none's is reported as equivalent, not
# killed. Usage: run.sh DIST (a release made by scripts/release.sh, after zig build).
cd "$(dirname "$0")/../../.." || exit 2
export TMPDIR=$PWD/.tmp/tmp
dist=$(cd "${1:?DIST}" && pwd) || exit 2
out=${OUT:-.tmp/stages-mutants}
mkdir -p "$out"
f=$out/stages.txt
: >"$f"
base=
for m in none no-replacement other-hash dev-on-check server-repo; do
	t0=$(date +%s)
	res=$(env -u DISPLAY -u WAYLAND_DISPLAY -u DBUS_SESSION_BUS_ADDRESS scripts/job.sh heavy --timeout 600 --peak -- tests/release/stages_mutants/mutant.sh "$m" "$dist" 2>&1)
	rc=$?
	line=$(grep '^MUTANT' <<<"$res")
	wit=$(grep '^WITNESS' <<<"$res" | awk '{ print $4 }')
	peak=$(grep -o 'memory.peak [0-9]* B' <<<"$res")
	case $m in none) base=$wit ;; *) [ -n "$wit" ] && [ "$wit" = "$base" ] && line="$line; EQUIVALENT (witness = none's)" ;; esac
	echo "${line:-MUTANT $m: no result (job rc $rc)} [$(($(date +%s) - t0)) s, $peak] witness ${wit:-none}" >>"$f"
	printf '%s\n' "$res" >"$out/$m.job"
	cp ".tmp/stages-mutant/$m/stages.tsv" "$out/$m.tsv" 2>/dev/null
	cp ".tmp/stages-mutant/$m/stages.log" "$out/$m.log" 2>/dev/null
done
echo done >>"$f"
cat "$f"
