#!/usr/bin/env bash
# zig build mandelbrot-kernels: the committed WGSL of packages/mandelbrot equals what the
# generator (tests/mandelbrot/gen.roc, the reify compiler) writes now.
# Usage: scripts/mandelbrot-kernels.sh <reify roc> <out dir>. BLESS=1 writes the files.
set -euo pipefail
roc="$1"
out="$2"
root="$(cd "$(dirname "$0")/.." && pwd)"
pkg="$root/packages/mandelbrot"
rm -rf "$out"
mkdir -p "$out/kernels"
"$roc" version
(cd "$root/tests/mandelbrot" && "$roc" gen.roc) > "$out/all.txt"
awk -v dir="$out/kernels" '
	/^\/\/== / { file = dir "/" $2 ".wgsl"; next }
	/^\/\/!! / { print > (dir "/refused.txt"); next }
	{ print > file }
' "$out/all.txt"
if [ -s "$out/kernels/refused.txt" ]; then
	echo "mandelbrot-kernels: a kernel was refused:" >&2
	cat "$out/kernels/refused.txt" >&2
	exit 1
fi
fail=0
count=0
for f in "$out"/kernels/*.wgsl; do
	name="$(basename "$f")"
	count=$((count + 1))
	if [ "${BLESS:-0}" = "1" ]; then
		cp "$f" "$pkg/$name"
	elif ! diff -u "$pkg/$name" "$f"; then
		echo "mandelbrot-kernels: $name is not the generator output (BLESS=1 writes it)" >&2
		fail=1
	fi
done
for g in "$pkg"/*.wgsl; do
	[ -e "$out/kernels/$(basename "$g")" ] || { echo "mandelbrot-kernels: no kernel printed for $(basename "$g")" >&2; fail=1; }
done
[ "$count" -gt 0 ] || { echo "mandelbrot-kernels: no kernels printed" >&2; exit 1; }
[ "$fail" = 0 ] && echo "mandelbrot-kernels: $count kernels equal the generator output"
exit "$fail"
