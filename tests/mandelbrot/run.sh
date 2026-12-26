#!/usr/bin/env bash
# zig build gpu-packages-test: packages/mandelbrot, the `where` fixture and `send!`, on CPU fakes of a
# GPU handle (tests/mandelbrot/app.roc, tests/unit/where_pkg/app.roc, tests/unit/send_fake/app.roc), and the mutants of
# tests/mandelbrot/mutants.py. The host is platforms/spec/host/main.zig.
# Usage: run.sh <roc> <zig> <out-dir>; run from the repo root.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -eu
roc=$1 zig=$2 out=$3
mkdir -p "$out"
"$zig" build-obj platforms/spec/host/main.zig -lc -O ReleaseSafe -femit-bin="$out/host.o"
for app in tests/mandelbrot/app.roc tests/unit/where_pkg/app.roc tests/unit/send_fake/app.roc; do
	name=$(basename "$(dirname "$app")")
	mapfile -t deps < <(scripts/source-deps.sh "$app")
	"$roc" build $ROC_LOWER ${deps[@]+"${deps[@]}"} --opt=speed --target=x64glibc --output="$out/$name.a" "$app"
	"$zig" build-exe "$out/host.o" "$out/$name.a" -lc -femit-bin="$out/$name"
	"$out/$name" run | tee "$out/$name.txt"
	if grep -q FAIL "$out/$name.txt" || ! grep -q ok "$out/$name.txt"; then
		echo "gpu-packages-test: $app failed" >&2
		exit 1
	fi
done
python3 -I tests/mandelbrot/mutants.py "$roc" "$zig" "$out/host.o"
