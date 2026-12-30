#!/usr/bin/env bash
# The copy check: a step of a game changes the lists of its state in place, however it reads
# `Controls`. tests/spec/copies.roc has the cases and bounds.txt the most allocations of a turn.
# Each case is a program of its own, in speed mode. The host
# (platform/host/host.zig) runs it with 1,000 and 10,000 bytes of state: after a warm-up, a turn
# makes no more Roc allocations than its bound, less the new box of the model, and both sizes give
# the same numbers.
#
#   tests/copies/run.sh [ROC] [x64|wasm32]...    (no target: both)
#
# SUITE=kit runs the turns of `Kit` of packages/rocco in place of these cases: the app is
# tests/rocco/kit/copies.roc with 1,000 and 10,000 entities, and its bounds are beside it. It needs
# scripts/fetch-rocconstein.sh. SUITE=handlers calls the handlers that boink generated for
# tests/spec/lambda_reads_tpl, with 1,000 and 10,000 rows. SUITE=limit bounds the memory that
# `Codec.msgpack` reserves for bad bytes (tests/copies/limit.roc). CASES names the cases to run (default: all of the bounds).
# ZIG and NODE name the tools (default: tools/zig/zig, tools/node/bin/node).
set -euo pipefail
cd "$(dirname "$0")/../.."
. scripts/roc-env.sh
roc=${1:-tools/roc/roc}
shift || true
targets=("$@")
[ ${#targets[@]} -gt 0 ] || targets=(x64 wasm32)
zig=${ZIG:-tools/zig/zig}
node=${NODE:-tools/node/bin/node}
here=tests/copies
case ${SUITE:-core} in
core) source=tests/spec/copies.roc bounds=$here/bounds.txt line=game work=.tmp/copies ;;
kit) source=tests/rocco/kit/copies.roc bounds=tests/rocco/kit/bounds.txt line=chosen work=.tmp/copies-kit ;;
handlers) source=tests/spec/lambda_reads_tpl/copies.roc bounds=tests/spec/lambda_reads_tpl/bounds.txt line=chosen work=.tmp/copies-handlers ;;
limit) source=$here/limit.roc bounds=$here/limit_bounds.txt line=chosen work=.tmp/copies-limit ;;
*)
	echo "copies: no suite $SUITE (core, kit, handlers, limit)" >&2
	exit 2
	;;
esac
mkdir -p "$work"

host() { # <zig command> <triple> <output> [flags]
	mkdir -p "$(dirname "$3")"
	"$zig" "$1" "$here/platform/host/host.zig" -target "$2" -O ReleaseSafe -fstrip -fcompiler-rt "${@:4}" \
		--cache-dir "$work/zig-cache" -femit-bin="$3"
}

# The app of a case is beside its source, because it imports the modules there.
app=${source%.roc}_case.roc
acts=
trap 'rm -f "$app" $acts' EXIT
if [ "${SUITE:-core}" = handlers ]; then
	# The generated module with its handlers exposed.
	acts=${source%/*}/ReadsActs.roc
	sed 's/^Reads :: \[\]\.{$/ReadsActs :: [].{\n\tact = |i, m, env| boink_acts(i, boink_cn0({}), m, env, 0, "").0\n\n\tact_with! = |i, m, env, ctx| boink_acts_with!(i, boink_cn0({}), m, env, 0, "", ctx)\n/' \
		tests/boink/lambda_reads/Reads.roc >"$acts"
	cp tests/boink/lambda_reads/Rows.roc "${source%/*}/Rows.roc"
	acts="$acts ${source%/*}/Rows.roc"
fi

# roc exits with a non-zero code on warnings, so the error count and the file decide.
build() { # <roc target> <output> <case>
	rm -f "$2"
	sed "s/^$line = none$/$line = $3/" "$source" >"$app"
	"$roc" build -j1 --opt=speed $ROC_LOWER --target="$1" --output="$2" "$app" >"$work/build.log" 2>&1 || true
	if [ ! -f "$2" ] || grep -qE '[1-9][0-9]* errors?\b' "$work/build.log"; then
		cat "$work/build.log" >&2
		return 1
	fi
}

if [ -n "${CASES:-}" ]; then
	grep -wE "^(${CASES// /|})" "$bounds" >"$work/bounds.txt"
	bounds=$work/bounds.txt
fi
mapfile -t cases < <(sed 's/#.*//' "$bounds" | awk 'NF { print $1 }')
status=0
for target in "${targets[@]}"; do
	case $target in
	x64) host build-lib x86_64-linux-none "$here/platform/targets/x64musl/libhost.a" -fPIC ;;
	wasm32) host build-obj wasm32-freestanding "$here/platform/targets/wasm32/host.wasm" ;;
	*)
		echo "copies: no target $target (x64, wasm32)" >&2
		exit 2
		;;
	esac
	: >"$work/$target.txt"
	for i in "${!cases[@]}"; do
		out=$work/${cases[$i]}-$target
		if [ "$target" = x64 ]; then
			build x64musl "$out" "${cases[$i]}" && "$out" >"$out.txt" || { status=1; continue; }
		else
			build wasm32 "$out" "${cases[$i]}" && "$node" "$here/run.mjs" "$out" >"$out.txt" || { status=1; continue; }
		fi
		# The number of the case in bounds.txt in place of the 0 of the program.
		sed "s/^0 /$i /" "$out.txt" >>"$work/$target.txt"
	done
	python3 -I "$here/compare.py" "$target" "$bounds" "$work/$target.txt" || status=1
done
exit $status
