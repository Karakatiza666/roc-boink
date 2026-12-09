#!/usr/bin/env bash
# The stamps of zig build web-apps and its parts web-apps-1..N (CI6). Run from the repo root.
#
#   scripts/web-apps-stamp.sh begin OUT ROC OPT FLAVOR K   before part K's first app: removes
#       OUT/web-apps.stamp and OUT/web-apps-K.stamp, writes OUT/web-apps-K.stamp.new
#   scripts/web-apps-stamp.sh end OUT K                    after part K's last app: puts the
#       part stamp in place
#   scripts/web-apps-stamp.sh all OUT ROC OPT FLAVOR N     writes OUT/web-apps.stamp when each
#       part stamp 1..N equals the stamp of the tree now; fails (and writes none) otherwise
#
# A stamp is scripts/build-stamp.sh ROC OPT and the flavor. OUT/web-apps.stamp means "every app of
# this tree is built" (spec-web-apps checks it, SPW2): only `all` writes it, and only when every
# part was built from the files of the tree as they are now.
set -u
cd "$(dirname "$0")/.." || exit 2
stamp() { scripts/build-stamp.sh "$1" "$2" && echo "flavor $3"; }
case ${1-} in
begin)
	out=$2 k=$6
	rm -f "$out/web-apps.stamp" "$out/web-apps-$k.stamp" && mkdir -p "$out" &&
		stamp "$3" "$4" "$5" > "$out/web-apps-$k.stamp.new"
	;;
end)
	mv "$2/web-apps-$3.stamp.new" "$2/web-apps-$3.stamp"
	;;
all)
	out=$2 n=$6
	rm -f "$out/web-apps.stamp"
	now=$(stamp "$3" "$4" "$5") || exit 1
	for k in $(seq 1 "$n"); do
		if [ "$(cat "$out/web-apps-$k.stamp" 2>/dev/null)" != "$now" ]; then
			echo "web-apps-stamp: part $k of $n is missing or not built from this tree ($out/web-apps-$k.stamp); zig build web-apps-$k" >&2
			exit 1
		fi
	done
	printf '%s\n' "$now" > "$out/web-apps.stamp.new" && mv "$out/web-apps.stamp.new" "$out/web-apps.stamp"
	;;
*)
	echo "usage: scripts/web-apps-stamp.sh begin|end|all ..." >&2
	exit 2
	;;
esac
