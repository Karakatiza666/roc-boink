# Mutants of packages/mandelbrot and of the CPU fake: each edit must make `roc test` of the
# package fail, or the app of tests/mandelbrot report a FAIL. Run by zig build
# gpu-packages-test (tests/mandelbrot/run.sh); alone, from the repo root:
#   python3 -I tests/mandelbrot/mutants.py ROC ZIG HOST.o
# Exits 1 when a mutant survives, does not apply or does not compile.
import os, shutil, subprocess, sys

roc, zig, host = sys.argv[1], sys.argv[2], os.path.abspath(sys.argv[3])
M = "packages/mandelbrot/Math.roc"
R = "packages/mandelbrot/Render.roc"
B = "packages/mandelbrot/Bla.roc"
K = "tests/mandelbrot/Fake.roc"
muts = [
    ("kernel: the orbit point of the step is one off", M, "z = inputs.orbit.at($k)\n", "z = inputs.orbit.at($k.plus_wrap(1).min(params.orbit_len.minus_wrap(1)))\n"),
    ("kernel: the orbit point of the escape test is one off", M, "full = inputs.orbit.at($k).add($dz)", "full = inputs.orbit.at($k.minus_wrap(1)).add($dz)"),
    ("kernel: rebasing is skipped", M, "if Math.below(size, $dz.norm_sq()) or ", "if "),
    ("render: the count of unfinished pixels stops early", R, "if Cpu.words_of(left) == [0] {", "if Cpu.words_of(left) != [] {"),
    ("bla: the kernel reads a wrong table level", M, "$offset = $offset.plus_wrap($count)", "$offset = $offset"),
    ("bla: the kernel skips the iterations of the level above", M, "$skip = $len\n", "$skip = $len.times_wrap(2)\n"),
    ("bla: the merge takes the two steps in the wrong order", B, "b: y.a.mul(x.b).add(y.b)", "b: x.a.mul(y.b).add(x.b)"),
    ("bla: the radius of a merged step ignores the second step", B, "room = y.r.sub(", "room = x.r.sub("),
    ("bla: the radius keeps 2^-20 of the step", B, "epsilon = { m: 1, e: -24 }", "epsilon = { m: 1, e: -20 }"),
    ("render: the last row of the grid is dropped", R, "y: (items + 4095).div_trunc_by(4096)", "y: items.div_trunc_by(4096).max(1)"),
    ("fake: a perturbation dispatch is ignored", K, "		out = Cpu.dispatch(kernel,", "		if kernel.source == Kernels.perturb.source {\n			put!(state)\n			return Ok({})\n		}\n		out = Cpu.dispatch(kernel,"),
]
work = os.path.join(".tmp", "mandelbrot-mutants")
killed = 0
for name, f, old, new in muts:
    shutil.rmtree(work, ignore_errors=True)
    for d in ["packages/mandelbrot", "packages/core", "packages/floatexp", "packages/bigfloat", "tests/mandelbrot"]:
        shutil.copytree(d, os.path.join(work, d))
    path = os.path.join(work, f)
    text = open(path).read()
    if text.count(old) != 1:
        print("NOT APPLIED:", name)
        continue
    open(path, "w").write(text.replace(old, new))
    env_lower = ["--specialize=yes"]
    try:
        test = subprocess.run([roc, "test", *env_lower, os.path.join(work, "packages/mandelbrot/main.roc")], capture_output=True, text=True, timeout=200)
        out = test.stdout + test.stderr
        failed = test.returncode != 0 and ("✗ fail" in out or "crashed" in out)
        if not failed:
            lib = os.path.join(work, "app.a")
            exe = os.path.join(work, "app")
            build = subprocess.run([roc, "build", *env_lower, "--opt=speed", "--target=x64glibc", "--output=" + lib, os.path.join(work, "tests/mandelbrot/app.roc")], capture_output=True, text=True, timeout=200)
            if build.returncode != 0:
                print("BROKEN  ", name, build.stdout + build.stderr)
                continue
            subprocess.run([zig, "build-exe", host, lib, "-lc", "-femit-bin=" + exe], check=True, timeout=200)
            run = subprocess.run([exe, "run"], capture_output=True, text=True, timeout=100)
            failed = run.returncode != 0 or "FAIL" in run.stdout
    except subprocess.TimeoutExpired:
        print("TIMEOUT:", name)
        continue
    killed += failed
    print("killed  " if failed else "SURVIVED", name)
shutil.rmtree(work, ignore_errors=True)
print(f"mandelbrot mutants: {killed} of {len(muts)} killed")
sys.exit(0 if killed == len(muts) else 1)
