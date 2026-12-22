#!/usr/bin/env bash
# zig build gpu-packages-test: build tests/numeric/product.roc at --opt=speed and print the time
# of a product of two 10000-digit BigFloat values. No time budget; the digits are checked.
# Usage: timing.sh <roc> <zig> <out-dir>; run from the repo root.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -eu
roc=$1 zig=$2 out=$3 count=200
mkdir -p "$out"
"$zig" build-obj platforms/spec/host/main.zig -lc -O ReleaseSafe -femit-bin="$out/host.o"
"$roc" build $ROC_LOWER --opt=speed --target=x64glibc --output="$out/product.a" tests/numeric/product.roc
"$zig" build-exe "$out/host.o" "$out/product.a" -lc -femit-bin="$out/product"
now() { date +%s%N; }
t0=$(now)
none=$("$out/product" 0)
t1=$(now)
one=$("$out/product" 1)
many=$("$out/product" "$count")
t2=$(now)
"$out/product" "$count" >/dev/null
t3=$(now)
python3 -I - "$none" "$one" "$many" "$count" $((t1 - t0)) $((t3 - t2)) <<'PY'
import sys
from decimal import Decimal, getcontext
none, one, many, count, t_none, t_many = sys.argv[1:]
count = int(count)
getcontext().prec = 10100
a = Decimal("1." + "1234567890" * 1000)
b = Decimal("0." + "9876543210" * 1000)
def fmt(x):
    m, e = f"{x:.39e}".split("e")
    return f"{m}e{int(e)}"
for got, want in ((none, a), (one, a * b), (many, a * b ** count)):
    if got != fmt(want):
        sys.exit(f"gpu-packages timing: wrong digits, got {got}, expected {fmt(want)}")
setup, total = int(t_none) / 1e6, int(t_many) / 1e6
print(f"bigfloat: read two 10000-digit values and print one: {setup:.1f} ms")
print(f"bigfloat: one 10000-digit product: {(total - setup) / count:.3f} ms (mean of {count})")
PY
