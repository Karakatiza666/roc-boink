#!/bin/sh
# L0 (b): run the glue spec on the throwaway platform; cold (--no-cache) then warm.
# Run from the repo root inside the capped scope.
E=experiments/l3-check/glue
O=.tmp/l3-check/glue-out
for run in cold warm warm2; do
	rm -rf $O
	[ $run = cold ] && C=--no-cache || C=
	/usr/bin/time -f "$run %e s %M KB" tools/roc/roc glue $C $E/Tree.roc $O $E/pf/main.roc 2>&1 | tail -20
done
cat $O/tree.txt
