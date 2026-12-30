#!/bin/sh
# The bounded pathological tests of packages/markdown (docs: 2.5 Limits): each case of
# tests/markdown/patho.roc at 1,000 and 2,000 units, with a limit of 10 s each, and the node
# count that the tree must have. Not a stress test: the sizes are small. The times (ms) show
# the growth. From the repository root: sh tests/markdown/patho.sh <roc>
set -eu
roc=${1:-tools/roc/roc}
out=${TMPDIR:-.tmp/tmp}/patho
mkdir -p "$(dirname "$out")"
scripts/roc-ok.sh "$roc" build tests/markdown/patho.roc --output="$out" > /dev/null
fail=0
# case, nodes at 1,000, nodes at 2,000
while read -r name n1 n2; do
	for pair in "1000 $n1" "2000 $n2"; do
		set -- $pair
		start=$(date +%s%N)
		got=$(timeout 10 "$out" "$name" "$1") || { echo "patho: $name $1: failed or over 10 s" >&2; fail=1; continue; }
		ms=$((($(date +%s%N) - start) / 1000000))
		if [ "$got" = "$name $1 $2" ]; then echo "patho: $name $1 ok ($ms ms)"; else echo "patho: $name $1: got '$got', want '$name $1 $2'" >&2; fail=1; fi
	done
done <<'CASES'
brackets 1 1
open_brackets 1 1
images 1 1
stars 1 1
star_pairs 2000 4000
underscores 1 1
quotes 1001 1001
lists 1001 1001
backticks 1000 2000
tags 1 1
refs 2 2
rows 1001 2001
urls 2999 5999
auto_underscores 1 1
auto_dots 1 1
ats 1 1
close_parens 3 3
CASES
exit $fail
