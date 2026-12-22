# Mutants of packages/bigfloat and packages/floatexp: each edit must make an expect fail (or
# crash) under `roc test`. Run by zig build gpu-packages-test; alone, from the repo root:
#   python3 -I tests/numeric/mutants.py [ROC]
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

roc = sys.argv[1] if len(sys.argv) > 1 else "tools/roc/roc"
B = "bigfloat/BigFloat.roc"
L = "bigfloat/Limbs.roc"
F = "floatexp/FloatExp.roc"
C = "floatexp/Complex.roc"
muts = [
    ("add: the carry is dropped", L, "$carry = sum.shr_zf_wrap(64).to_u64_wrap()", "$carry = 0"),
    ("add: the top carry limb is dropped", L, "if ($carry == 0) $out else $out.append($carry)\n\t}\n\n\t## `a - b`", "$out\n\t}\n\n\t## `a - b`"),
    ("sub: the borrow chain stops at an equal limb", L, " or (x == y and $borrow == 1)", ""),
    ("mul: the third word of a column is dropped", L, "$high = $high + 1", "$high = $high"),
    ("shl: the bits between limbs are dropped", L, "$carry = x.shr_zf_wrap(64 - bits)", "$carry = 0"),
    ("round: ties go up", B, "(odd or lost or", "(Bool.True or odd or lost or"),
    ("round: the bits below the tie are not seen", B, "(odd or lost or Limbs.any_below(n, drop - 1))", "(odd or (lost and Limbs.any_below(n, 0)))"),
    ("round: no renormalize after a carry", B, "carried = if (over) len + 1 else len", "carried = len"),
    ("normalize skipped: a short value is not shifted up", B, "Limbs.shl(n, target - len).take_first(p)", "n.concat(List.repeat(0, p)).take_first(p)"),
    ("mul: sign rule", B, "from_parts(a.neg != b.neg, Limbs.mul", "from_parts(a.neg, Limbs.mul"),
    ("add: the sign of the smaller value wins", B, "Before => BigFloat.from_parts(b.neg,", "Before => BigFloat.from_parts(a.neg,"),
    ("compare: two negative values in the wrong order", B, "BigFloat.compare_magnitude(b, a)", "BigFloat.compare_magnitude(a, b)"),
    ("to_f64: no sticky from the lower limbs", B, " or Limbs.any_below(x.limbs, 64 * (x.prec - 1))", ""),
    ("to_str: ties go up", B, "up = half and (r.lost or Limbs.at(whole, 0).bitwise_and(1) == 1)", "up = half"),
    ("from_str: the lost remainder is dropped", B, "d.lost, prec)", "Bool.False, prec)"),
    ("FloatExp: normalize skipped in mul", F, "mul = |a, b| FloatExp.normalize({ m: a.m * b.m, e: a.e + b.e })", "mul = |a, b| { m: a.m * b.m, e: a.e + b.e }"),
    ("FloatExp: normalize skipped in add", F, "FloatExp.normalize({ m: a.m + b.m * pow2(0 - gap), e: a.e })", "{ m: a.m + b.m * pow2(0 - gap), e: a.e }"),
    ("FloatExp: the gap test is too short", F, "if gap > 25 {", "if gap > 23 {"),
    ("FloatExp: compare ignores the sign of the exponent order", F, "if ((a.e < b.e) == (sa > 0)) Less else Greater", "if (a.e < b.e) Less else Greater"),
    ("Complex: normalize skipped", C, "{ re: z.re * a * b, im: z.im * a * b, e: z.e + k }", "{ re: z.re, im: z.im, e: z.e }"),
    ("Complex: sign rule of the product", C, "a.re * b.re - a.im * b.im", "a.re * b.re + a.im * b.im"),
    ("Complex: the exponent gap is ignored", C, "s = FloatExp.pow2(0 - gap)", "s = 1"),
    ("Complex: abs_lt reversed", C, "a.norm_sq().compare(b.norm_sq()) == Less", "a.norm_sq().compare(b.norm_sq()) == Greater"),
]
work = os.path.join(".tmp", "numeric-mutants")
killed = 0
for name, f, old, new in muts:
    shutil.rmtree(work, ignore_errors=True)
    pkg = f.split("/")[0]
    shutil.copytree(os.path.join("packages", pkg), os.path.join(work, pkg))
    path = os.path.join(work, f)
    text = open(path).read()
    if text.count(old) != 1:
        print("NOT APPLIED:", name)
        continue
    open(path, "w").write(text.replace(old, new))
    try:
        r = subprocess.run([roc, "test", "--specialize=yes", os.path.join(work, pkg, "main.roc")], capture_output=True, text=True, timeout=120)
    except subprocess.TimeoutExpired:
        print("TIMEOUT:", name)
        continue
    out = r.stdout + r.stderr
    failed = r.returncode != 0 and ("✗ fail" in out or "crashed" in out)
    killed += failed
    print("killed  " if failed else "SURVIVED" if r.returncode == 0 else "BROKEN  ", name)
shutil.rmtree(work, ignore_errors=True)
print(f"numeric mutants: {killed} of {len(muts)} killed")
sys.exit(0 if killed == len(muts) else 1)
