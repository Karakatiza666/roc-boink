#!/usr/bin/env bash
# Is a Roc nightly compatible with this repo? (docs/gpu/improve-C-effects-tooling.md 4;
# roc-gui's daily "Nightly compatibility" job, run by hand before a pin move.)
#
#   scripts/nightly-compat.sh NIGHTLY [--baseline] [--only a,b] [--skip a,b] [--no-matrix]
#     NIGHTLY       e.g. nightly-2026-11-20-abc1234 (or 2026-11-20-abc1234)
#     --baseline    also run the matrix with the pinned compiler (in its own copy of the tree);
#                   without it the pinned results are .tmp/ci/results.tsv of the last
#                   scripts/ci.sh run, when there is one
#     --only/--skip passed to scripts/ci.sh (step names: scripts/ci.sh --list)
#     --no-matrix   only the compiler repros
#
# 1. Downloads the nightly (GitHub roc-lang/nightlies) into .tmp/nightly-compat/NIGHTLY/
#    (the archive is unpacked in a directory of its own; its sha256 is printed).
# 2. Copies the working tree (tracked and untracked files, not ignored ones) into
#    .tmp/nightly-compat/NIGHTLY/tree, moves every pin there to NIGHTLY (.roc-version, the
#    `roc:` of every .roc header, the desktop host's ROC_NIGHTLY), and runs scripts/ci.sh
#    in the copy with the new compiler (each step capped there). The real tree is not touched.
# 3. Runs tests/desktop/compiler-repros (docs/gpu/roc-compiler-bugs.md) with the pinned and the
#    new compiler, each capped (MemoryMax 16G, 300 s): 1, 2, 3, 4, 5 and 8. Repro 6 (a
#    compile-time stack overflow of deep recursion) is a stress case and is never run here.
# 4. Prints a table per step and per repro, pinned against new, and names the regressions
#    (pass on the pinned compiler, fail on the new one) and the fixes.
#
# Exit code: 0 no regression, 1 a regression, 2 setup failure (download, copy).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
if [ $# -lt 1 ] || [ "${1#-}" != "$1" ]; then
	sed -n '2,/^set -u/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
	exit 2
fi
N=${1#nightly-}
NIGHTLY=nightly-$N
shift
BASELINE=0
MATRIX=1
CI_ARGS=()
while [ $# -gt 0 ]; do
	case $1 in
	--baseline) BASELINE=1; shift ;;
	--no-matrix) MATRIX=0; shift ;;
	--only | --skip) CI_ARGS+=("$1" "$2"); shift 2 ;;
	*) echo "nightly-compat: unknown argument $1"; exit 2 ;;
	esac
done
case $N in
[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-[0-9a-f]*) ;;
*) echo "nightly-compat: not a nightly name: $NIGHTLY (nightly-YYYY-MM-DD-hash)"; exit 2 ;;
esac
PINNED=$(tr -d ' \n' < .roc-version)
PROC=$ROOT/tools/roc/roc
W=$ROOT/.tmp/nightly-compat/$NIGHTLY
mkdir -p "$W" "$ROOT/.tmp/tmp"
export TMPDIR=$ROOT/.tmp/tmp
cap() { systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout "$@"; }

# ---------------------------------------------------------------- 1. the compiler
NROC=$W/roc
if [ ! -x "$NROC" ]; then
	case $(uname -m) in
	x86_64) arch=x86_64 ;;
	aarch64) arch=arm64 ;;
	*) echo "nightly-compat: unsupported arch"; exit 2 ;;
	esac
	url="https://github.com/roc-lang/nightlies/releases/download/$NIGHTLY/roc_nightly-linux_$arch-$N.tar.gz"
	rm -rf "$W/download" "$W/unpacked"
	mkdir -p "$W/download" "$W/unpacked"
	echo "[compat] downloading $url"
	if ! timeout 300 curl -sSfL -o "$W/download/roc.tar.gz" "$url"; then
		echo "[compat] download failed: $url"
		exit 2
	fi
	echo "[compat] sha256 $(sha256sum "$W/download/roc.tar.gz" | cut -d' ' -f1)"
	tar -xzf "$W/download/roc.tar.gz" -C "$W/unpacked" || exit 2
	bin=$(find "$W/unpacked" -type f -name roc | head -1)
	[ -n "$bin" ] || { echo "[compat] no roc binary in the archive"; exit 2; }
	cp "$bin" "$NROC" && chmod +x "$NROC"
fi
got=$("$NROC" version 2>&1 | head -1)
echo "[compat] new: $got"
echo "[compat] pinned: $("$PROC" version 2>&1 | head -1)"
case $got in *"$NIGHTLY"*) ;; *) echo "[compat] the binary is not $NIGHTLY"; exit 2 ;; esac

# ---------------------------------------------------------------- 2. copies of the tree
# copy DIR NIGHTLY: the working tree into DIR with every pin moved to NIGHTLY.
copy() {
	rm -rf "$1"
	mkdir -p "$1"
	if [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$ROOT" ]; then
		git ls-files -co --exclude-standard -z | tar -c --null --ignore-failed-read -T - -f - 2>/dev/null | tar -x -C "$1" || return 1
	else
		# Not a git checkout of its own (a copy): everything but build outputs and scratch.
		tar -c --exclude=./.tmp --exclude=./.zig-cache --exclude=./zig-pkg --exclude=./tools --exclude=./zig-out --exclude=./build --exclude=./dist --exclude=node_modules -f - . | tar -x -C "$1" || return 1
	fi
	ln -s "$ROOT/tools" "$1/tools"
	printf '%s\n' "$2" > "$1/.roc-version"
	find "$1" -name '*.roc' -not -path "$1/tools/*" -exec sed -i "s/roc: *\"nightly-[0-9a-z-]*\"/roc: \"$2\"/" {} +
	sed -i "s/ROC_NIGHTLY = \"nightly-[0-9a-z-]*\"/ROC_NIGHTLY = \"$2\"/" "$1/platforms/desktop/host/main.zig"
}

NEW_RESULTS=$W/results-new.tsv
OLD_RESULTS=""
if [ $MATRIX -eq 1 ]; then
	echo "[compat] copying the tree to $W/tree (pins moved to $NIGHTLY)"
	copy "$W/tree" "$NIGHTLY" || { echo "[compat] copy failed"; exit 2; }
	echo "[compat] the matrix with $NIGHTLY (logs: $W/tree/.tmp/ci/)"
	(cd "$W/tree" && scripts/ci.sh --roc "$NROC" --results "$NEW_RESULTS" "${CI_ARGS[@]}")
	if [ $BASELINE -eq 1 ]; then
		echo "[compat] the matrix with the pinned $PINNED (logs: $W/base/.tmp/ci/)"
		copy "$W/base" "$PINNED" || { echo "[compat] copy failed"; exit 2; }
		OLD_RESULTS=$W/results-pinned.tsv
		(cd "$W/base" && scripts/ci.sh --roc "$PROC" --results "$OLD_RESULTS" "${CI_ARGS[@]}")
	elif [ -f "$ROOT/.tmp/ci/results.tsv" ]; then
		OLD_RESULTS=$ROOT/.tmp/ci/results.tsv
		echo "[compat] pinned results: the last scripts/ci.sh run ($OLD_RESULTS, $(date -r "$OLD_RESULTS" '+%F %R'))"
	fi
fi

# ---------------------------------------------------------------- 3. the compiler repros
R=tests/desktop/compiler-repros
RW=$W/repros
mkdir -p "$RW"
# repro NUM LABEL ROC: one line "status<TAB>detail"
repro() {
	n=$1 roc=$2 tag=$3
	out=$RW/$n-$tag
	log=$out.log
	code=0
	case $n in
	1) cap 300 "$roc" build --no-cache -j1 --opt=speed --target=x64glibc --output="$out.a" $R/1-lir-gen-closure-list/app.roc > "$log" 2>&1 || code=$? ;;
	2 | 3)
		dir=$(ls -d $R/$n-*)
		cap 300 "$roc" build --no-cache -j1 --opt=speed --output="$out.bin" "$dir/main.roc" > "$log" 2>&1 || code=$?
		if [ -x "$out.bin" ] && [ $code -le 2 ]; then
			res=$(cap 60 "$out.bin" 2>&1 | head -3 | tr '\n' ' ')
			printf 'runs\t%s\n' "$res"
			return
		fi
		;;
	4) cap 300 "$roc" build --no-cache -j1 --opt=dev --target=x64glibc --output="$out.a" $R/4-boxy-local-closure/app.roc > "$log" 2>&1 || code=$? ;;
	5)
		# The patch on a scratch copy of the platform (never the real tree).
		rm -rf "$RW/t5-$tag" && mkdir -p "$RW/t5-$tag"
		cp -r platforms packages examples "$RW/t5-$tag/"
		if ! (cd "$RW/t5-$tag" && patch -s -p1 < "$ROOT/$R/5-monotype-await-io/await_for.patch") > "$log" 2>&1; then
			printf 'error\tthe patch does not apply\n'
			return
		fi
		cap 300 "$roc" build --no-cache -j1 --opt=speed --target=x64glibc --output="$out.a" "$RW/t5-$tag/examples/desktop/counter.roc" >> "$log" 2>&1 || code=$?
		;;
	8) cap 300 "$roc" check --no-cache -j1 $R/8-check-alias-nominal-same-name/main.roc > "$log" 2>&1 || code=$? ;;
	esac
	sum=$(grep -E '[0-9]+ errors? and [0-9]+ warnings?' "$log" | tail -1)
	errs=$(printf '%s' "$sum" | grep -oE '^[^0-9]*[0-9]+' | grep -oE '[0-9]+$')
	# roc exits 2 on warnings only (the pin mismatch warning is one): "0 errors" is a pass.
	if { [ $code -eq 0 ] || [ $code -eq 2 ]; } && [ "${errs:-1}" -eq 0 ]; then
		printf 'ok\t%s\n' "$sum"
	elif [ $code -ge 124 ]; then
		printf 'crash\texit %s %s\n' "$code" "$(grep -oE 'Segmentation fault|SIGTRAP|Illegal instruction|panic[^.]*' "$log" | head -1)"
	else
		printf 'error\texit %s %s\n' "$code" "$(printf '%s' "$sum")"
	fi
}

echo "[compat] compiler repros (logs: $RW/)"
REG=0
FIX=0
printf '\n%-6s | %-40s | %-40s | %s\n' "repro" "pinned $PINNED" "new $NIGHTLY" "change"
printf '%s\n' "-------+------------------------------------------+------------------------------------------+-----------"
for n in 1 2 3 4 5 8; do
	a=$(repro $n "$PROC" pinned)
	b=$(repro $n "$NROC" new)
	sa=${a%%	*} sb=${b%%	*}
	change=""
	if [ "$sa" != "$sb" ]; then
		if [ "$sa" = ok ] || [ "$sa" = runs ]; then change="REGRESSION"; REG=$((REG + 1)); fi
		if [ "$sb" = ok ] || [ "$sb" = runs ]; then change="fixed"; FIX=$((FIX + 1)); fi
	elif [ "$sa" = runs ] && [ "${a#*	}" != "${b#*	}" ]; then
		change="output differs"
		REG=$((REG + 1))
	fi
	printf '%-6s | %-40.40s | %-40.40s | %s\n' "$n" "$(printf '%s' "$a" | tr '\t' ' ')" "$(printf '%s' "$b" | tr '\t' ' ')" "$change"
done
echo "(6 is not run: a stress case. Expected on $PINNED: 1-5 ok (2 prints [2.0], 3 prints 1), 8 crashes.)"

# ---------------------------------------------------------------- 4. the matrix table
if [ $MATRIX -eq 1 ]; then
	printf '\n%-20s | %-8s | %-8s | %s\n' "step" "pinned" "new" "change"
	printf '%s\n' "---------------------+----------+----------+-----------"
	while IFS='	' read -r name st _secs note; do
		old="-"
		[ -n "$OLD_RESULTS" ] && old=$(awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$OLD_RESULTS" | tail -1)
		[ -z "$old" ] && old="-"
		change=""
		if [ "$st" = fail ] && { [ "$old" = pass ] || [ "$old" = warn ]; }; then change="REGRESSION: $note"; REG=$((REG + 1)); fi
		if [ "$st" = fail ] && [ "$old" = "-" ]; then change="fails (no pinned result): $note"; REG=$((REG + 1)); fi
		if [ "$st" = pass ] && [ "$old" = fail ]; then change="fixed"; FIX=$((FIX + 1)); fi
		printf '%-20s | %-8s | %-8s | %s\n' "$name" "$old" "$st" "$change"
	done < "$NEW_RESULTS"
fi

echo
if [ $REG -gt 0 ]; then
	echo "[compat] $NIGHTLY: $REG regression(s), $FIX fix(es) against $PINNED"
	exit 1
fi
echo "[compat] $NIGHTLY: no regression against $PINNED ($FIX fix(es))"
exit 0
