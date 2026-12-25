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
P = "packages/mandelbrot/Paint.roc"
P = "packages/mandelbrot/Paint.roc"
muts = [
    ("kernel: the orbit point of the step is one off", M, "z = inputs.orbit.at($k)\n", "z = inputs.orbit.at($k.plus_wrap(1).min(params.orbit_len.minus_wrap(1)))\n"),
    ("kernel: the orbit point of the escape test is one off", M, "full = inputs.orbit.at($k).plus($dz)", "full = inputs.orbit.at($k.minus_wrap(1)).plus($dz)"),
    ("kernel: rebasing is skipped", M, "if Math.below(size, $dz.norm_sq()) or ", "if "),
    ("render: the count of unfinished pixels stops early", R, "$left = if (unfinished == 0) 0 else", "$left = if (unfinished <= 50) 0 else"),
    ("kernel: rebasing is skipped in F32", M, "\n\t\t\tif size < nx * nx + ny * ny or ", "\n\t\t\tif "),
    ("kernel: rebasing is skipped in the F32 turns of the deep kernel", M, "\n\t\t\t\t\tif size < nx * nx + ny * ny or ", "\n\t\t\t\t\tif "),
    ("kernel: F32 turns ignore the table", M, " or (big < Math.wide and $k.minus_wrap(1).bitwise_and(mask) == 0)", " or (big < Math.wide and $k.minus_wrap(1).bitwise_and(mask) == 99)"),
    ("kernel: F32 turns drop the pixel", M, "\n\t\t\t\t\tnx = r * $x - i * $y + dcr", "\n\t\t\t\t\tnx = r * $x - i * $y + dcr * 0"),
    ("render: a pass does not follow the clock", R, "(chunk.to_u64() * ms // took).to_u32_wrap()", "chunk"),
    ("render: the end is not presented", R, "last = $left == 0 and block == 1", "last = Bool.False"),
    ("bla: the kernel reads a wrong table level", M, "$offset = $offset.plus_wrap($count)", "$offset = $offset"),
    ("bla: the kernel skips the iterations of the level above", M, "$skip = $len\n", "$skip = $len.times_wrap(2)\n"),
    ("bla: the merge takes the two steps in the wrong order", B, "b: y.a.times(x.b).plus(y.b)", "b: x.a.times(y.b).plus(x.b)"),
    ("bla: the radius of a merged step ignores the second step", B, "room = y.r.minus(", "room = x.r.minus("),
    ("bla: the radius keeps 2^-20 of the step", B, "epsilon = { m: 1, e: -24 }", "epsilon = { m: 1, e: -20 }"),
    ("render: the last row of the grid is dropped", R, "y: (items + 4095).div_trunc_by(4096)", "y: items.div_trunc_by(4096).max(1)"),
    ("fake: a perturbation dispatch is ignored", K, "		out = Cpu.dispatch(kernel,", "		if kernel.source == Kernels.perturb.source {\n			put!(state)\n			return Ok({})\n		}\n		out = Cpu.dispatch(kernel,"),
    ("reuse: a pixel between two old points takes the state of one", M, "hit: if (same) 2 else 1", "hit: 2"),
    ("reuse: a pixel that reached a lower limit does not go on", M, "params.reuse == 2 and done != 3 {\n\t\t\t0", "params.reuse == 2 and done != 3 {\n\t\t\tdone"),
    ("reuse: the states of another reference go over", R, "old.anchor.re == next.anchor.re and old.anchor.im == next.anchor.im and ", ""),
    ("reuse: grids that do not meet share states", R, "aligned = view.scale.m == old.scale.m and finer.abs() <= 4 and whole(shift_x * 128) and whole(shift_y * 128)", "aligned = Bool.True"),
    ("reuse: the preview goes up where the drag goes down", R, "shift_y = half(picture.height) - Camera", "shift_y = half(picture.height) + Camera"),
    ("reuse: the new picture starts without the old one under it", R, "lay_params).append(Buf(next.room.spare)), items)?", "lay_params).append(Buf(old.room.next)), items)?"),
    ("render: passes get ever shorter on a busy GPU", R, "took > ms and before.chunk > chunk and took * 4 > before.took * 3", "Bool.False"),
    ("sketch: it goes on from the last one", R, "from = if (part == First) pad.blank else room.now", "from = if (part == First and picture.width == 0) pad.blank else room.now"),
    ("sketch: each piece starts again", R, "from = if (part == First) pad.blank else room.now", "from = if (part == First or picture.width > 0) pad.blank else room.now"),
    ("sketch: the grid ends before the surface", R, "(n + side - 1).div_trunc_by(side) + 1", "(n + side - 1).div_trunc_by(side)"),
    ("scene: the coarser picture is on top", R, "if (b.grain < a.grain) Some", "if (b.grain > a.grain) Some"),
    ("scene: the second picture is not drawn", M, "if spot.hit != 0 {", "if spot.hit == 99 {"),
    ("scene: the second picture shows unfinished pixels", M, "Math.outcome(inputs.rest.at(from), inputs", "Math.outcome(1 + inputs.rest.at(from) * 0, inputs"),
    ("reuse: the kept picture is the buffer of the next pass", R, "				keep!($picture, $times)\n", "				keep!({ ..$picture, room }, $times)\n"),
    ("smooth: one log is dropped", P, "Paint.log2(Paint.log2(size)) * 65536", "Paint.log2(size) * 65536"),
    ("smooth: the fraction is dropped", P, "n.plus_wrap(4).times_wrap(65536).minus_wrap(fraction)", "n.plus_wrap(4).times_wrap(65536).minus_wrap(fraction).bitwise_and(0xFFFF_0000)"),
    ("smooth: log2 takes the mantissa as linear", P, "(t + t * (1 - t) * p)", "(t + t * (1 - t) * p * 0)"),
    ("smooth: the F32 kernel escapes at 4", M, "if size > 256 {\n\t\t\t\t$size = size", "if size > 4 {\n\t\t\t\t$size = size"),
    ("smooth: the shallow kernel escapes at 4", M, "if size > 256 {\n\t\t\t\t$x = nx", "if size > 4 {\n\t\t\t\t$x = nx"),
    ("smooth: the F32 turns of the deep kernel escape at 4", M, "if size > 256 {\n\t\t\t\t\t\t$x = nx", "if size > 4 {\n\t\t\t\t\t\t$x = nx"),
    ("smooth: the floatexp turns of the deep kernel escape at 4", M, "size.e > 8 or (size.e == 8", "size.e > 2 or (size.e == 2"),
    ("palette: the phase loses the fraction", P, "word.bitwise_and(0x003F_FFFF).to_f32()", "word.bitwise_and(0x003F_0000).to_f32()"),
    ("palette: a count past the limit of the view keeps its colour", M, " or word.div_trunc_by(65536) > limit {", " {"),
    ("palette: the period is half", P, "word.bitwise_and(0x003F_FFFF)", "word.bitwise_and(0x001F_FFFF)"),
]
work = os.path.join(".tmp", "mandelbrot-mutants")
killed = 0
for name, f, old, new in muts:
    shutil.rmtree(work, ignore_errors=True)
    for d in ["packages/mandelbrot", "packages/core", "tests/mandelbrot"]:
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
