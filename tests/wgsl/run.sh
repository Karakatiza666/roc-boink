#!/usr/bin/env bash
# zig build wgsl-test: the wgsl package and its kernels, with the reify compiler.
# Usage: tests/wgsl/run.sh <reify roc> <out dir> [naga]
# 1. roc test of packages/wgsl and of tests/wgsl/main.roc (the differential expects).
# 2. Each kernel that tests/wgsl/main.roc prints, against tests/wgsl/expected/<name>.wgsl
#    (BLESS=1 writes the goldens).
#    Before that: the message texts (messages.roc), the reports of refused.roc and their mutants.
# 3. naga validates each kernel, if a naga binary is given.
# 4. The mutants of packages/wgsl (tests/wgsl/mutants.py): each must fail a expect.
set -euo pipefail
roc="$1"
out="$2"
naga="${3:-}"
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
rm -rf "$out"
mkdir -p "$out/kernels"
"$roc" version
"$roc" test "$root/packages/wgsl/main.roc"
"$roc" test "$here/main.roc"
"$roc" test "$here/messages.roc"
"$here/refused.sh" "$roc"
(cd "$root" && python3 -I tests/wgsl/mutants.py "$roc")
(cd "$here" && "$roc" main.roc) > "$out/all.txt"
awk -v dir="$out/kernels" '
	/^\/\/== / { file = dir "/" $2 ".wgsl"; next }
	/^\/\/!! / { print > (dir "/refused.txt"); next }
	{ print > file }
' "$out/all.txt"
if [ -s "$out/kernels/refused.txt" ]; then
	echo "wgsl-test: a kernel was refused:" >&2
	cat "$out/kernels/refused.txt" >&2
	exit 1
fi
fail=0
count=0
for f in "$out"/kernels/*.wgsl; do
	name="$(basename "$f")"
	count=$((count + 1))
	golden="$here/expected/$name"
	if [ "${BLESS:-0}" = "1" ]; then
		mkdir -p "$here/expected"
		cp "$f" "$golden"
	elif ! diff -u "$golden" "$f"; then
		echo "wgsl-test: $name differs from its golden (BLESS=1 writes it)" >&2
		fail=1
	fi
	if [ -n "$naga" ]; then
		if ! "$naga" "$f" > "$out/kernels/$name.naga.txt" 2>&1; then
			cat "$out/kernels/$name.naga.txt" >&2
			echo "wgsl-test: naga refused $name" >&2
			fail=1
		fi
	fi
done
for g in "$here"/expected/*.wgsl; do
	[ -e "$out/kernels/$(basename "$g")" ] || { echo "wgsl-test: no kernel printed for $(basename "$g")" >&2; fail=1; }
done
if [ "$count" -eq 0 ]; then
	echo "wgsl-test: no kernels printed" >&2
	exit 1
fi
if [ -n "$naga" ]; then
	echo "wgsl-test: $count kernels, goldens and naga validation"
else
	echo "wgsl-test: $count kernels, goldens; naga not given (-Dnaga or NAGA), so no WGSL validation"
fi
exit "$fail"
