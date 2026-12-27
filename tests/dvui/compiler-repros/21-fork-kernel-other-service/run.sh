#!/usr/bin/env bash
# usage: ./run.sh path/to/roc path/to/zig [path/to/ZigGlue.roc]
# (ZigGlue.roc: Roc's Zig glue script; default: the copy in platforms/blitz/glue of roc-boink.)
# pf/: a platform with three entries, as a host of forking services uses them: `roc_service`
# (start a service or step it), `roc_kernel` (make a lane of a kernel, or run one chunk on it)
# and `roc_fork_join` (the next turn after a fork). The app lists two services (Forks.roc,
# Wide.roc) in `main.services`, an optional field of the nominal `M`. host.zig starts "forker"
# and sends it [1, 2, 3], [] and [4]. Each message forks on kernel "double" (2 b + 3), then on
# kernel "inc" (b + 1): the right answers are "6 8 10", "" and "12".
# host.zig imports glue/roc_platform_abi.zig, made in the temp directory by `roc glue ZigGlue.roc`.
# The second run is the same platform with `roc_kernel` listed before `roc_fork_join`.
R=$(realpath "$1"); Z=$(realpath "$2"); cd "$(dirname "$0")" || exit 2
G=$(realpath "${3:-../../../../platforms/blitz/glue/ZigGlue.roc}") || exit 2
T=$(mktemp -d "${TMPDIR:-/tmp}/forkrepro.XXXXXX") || exit 2
trap 'rm -r "${T:?}"' EXIT
"$R" version
mkdir "$T/glue" && cp host.zig "$T/"
"$R" glue "$G" "$T/glue" pf/main.roc < /dev/null > "$T/glue.log" 2>&1 || { cat "$T/glue.log"; exit 1; }
"$Z" build-obj "$T/host.zig" -lc -O Debug -femit-bin="$T/host.o" --cache-dir "$T/zc" --global-cache-dir "$T/zgc" || exit 1
cp -r pf main.roc Forks.roc Wide.roc "$T/"
mkdir "$T/b" && cp -r pf main.roc Forks.roc Wide.roc "$T/b/"
sed -i '/"roc_fork_join": fork_join_for_host,/d; s/"roc_service": service_for_host,/"roc_service": service_for_host,\n\t\t"roc_fork_join": fork_join_for_host,/' "$T/b/pf/main.roc"
for dir in "$T" "$T/b"; do
	[ "$dir" = "$T/b" ] && echo "== provides order: roc_kernel, roc_service, roc_fork_join"
	[ "$dir" = "$T" ] && echo "== provides order: roc_fork_join, roc_kernel, roc_service"
	for o in "--opt=dev --specialize=yes" "--opt=dev --specialize=no" "--opt=speed --specialize=yes" "--opt=speed --specialize=no"; do
		(cd "$dir" && XDG_CACHE_HOME=$T/c timeout 300 "$R" build $o --output="$T/app.a" main.roc) > "$T/log" 2>&1 || { echo "$o: build failed"; tail -20 "$T/log"; continue; }
		cc -o "$T/q" "$T/host.o" "$T/app.a" -lm || continue
		echo "$o: $("$T/q" forker 2>&1 | tr '\n' ' ')"
	done
done
