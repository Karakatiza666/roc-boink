# Mutants of packages/mandelbrot and of the CPU fake: each edit must make `roc test` of the
# package fail, or the app of tests/mandelbrot report a FAIL. Run by zig build
# gpu-packages-test (tests/mandelbrot/run.sh); alone, from the repo root:
#   python3 -I tests/mandelbrot/mutants.py ROC ZIG HOST.o
# Exits 1 when a mutant survives, does not apply or does not compile.
import concurrent.futures, os, shutil, subprocess, sys

roc, zig, host = sys.argv[1], sys.argv[2], os.path.abspath(sys.argv[3])
M = "packages/mandelbrot/Math.roc"
R = "packages/mandelbrot/Render.roc"
B = "packages/mandelbrot/Bla.roc"
C = "packages/mandelbrot/Camera.roc"
K = "tests/mandelbrot/Fake.roc"
L = "packages/mandelbrot/Levels.roc"
P = "packages/mandelbrot/Paint.roc"
S = "packages/mandelbrot/Series.roc"
T = "packages/mandelbrot/Rest.roc"
X = "packages/mandelbrot/Samples.roc"
Y = "packages/mandelbrot/Sampler.roc"
H = "packages/mandelbrot/Check.roc"
O = "packages/mandelbrot/Orbit.roc"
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
    ("render: a short time from the clock counts as it is", R, "done.busy_ns.max(1_000_000)", "done.busy_ns"),
    ("render: two passes do not count together", R, "took.max((before.took + took) // 2) else took", "took else took"),
    ("render: the count is not waited for", R, "waited = if (counting or ran == 0 or", "waited = if (ran == 0 or"),
    ("render: the end is not presented", R, "last = $left == 0 and block == 1", "last = Bool.False"),
    ("bla: the kernel reads a wrong table level", M, "$offset = $offset.plus_wrap($count)", "$offset = $offset"),
    ("bla: the kernel skips the iterations of the level above", M, "$skip = $len\n", "$skip = $len.times_wrap(2)\n"),
    ("bla: the merge takes the two steps in the wrong order", B, "b: sum(product(y.a, x.b), y.b)", "b: sum(product(x.a, y.b), x.b)"),
    ("bla: each merge rounds to F32", B, "wide({ re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re,", "wide({ re: (a.re * b.re - a.im * b.im).to_f32_wrap().to_f64(), im: (a.re * b.im + a.im * b.re).to_f32_wrap().to_f64(),"),
    ("orbit: a point on the circle is outside", O, "$z.re.square().plus($z.im.square()).order_relative_to(four) == After", "Bool.True"),
    ("orbit: a point just outside the circle is inside", O, "$z.re.square().plus($z.im.square()).order_relative_to(four) == After", "Bool.False"),
    ("orbit: a center on the real axis has the step of the others", O, "if (c.im.is_zero()) walk", "if (Bool.False) walk"),
    ("orbit: every center has the step of the real axis", O, "if (c.im.is_zero()) walk", "if (Bool.True) walk"),
    ("orbit: apart does not double the product", O, "z.re.times(z.im).times_pow2(1)", "z.re.times(z.im)"),
    ("orbit: each point is the nearest one", O, "Complex.from_f64(x - (x * off.re - y * off.im), y - (x * off.im + y * off.re))", "Complex.from_f64(x, y)"),
    ("bla: the radius of a merged step ignores the second step", B, "room = y.r.minus(", "room = x.r.minus("),
    ("bla: the radius keeps 2^-20 of the step", B, "epsilon = { m: 1, e: -24 }", "epsilon = { m: 1, e: -20 }"),
    ("render: the last row of the grid is dropped", R, "y: (items + 4095).div_trunc_by(4096)", "y: items.div_trunc_by(4096).max(1)"),
    ("fake: a perturbation dispatch is ignored", K, "	out = Cpu.dispatch(kernel,", "	if kernel.source == Kernels.perturb.source {\n		return Ok(state)\n	}\n	out = Cpu.dispatch(kernel,"),
    ("reuse: a pixel between two old points takes the state of one", M, "hit: if (same) 2 else 1", "hit: 2"),
    ("reuse: a pixel that reached a lower limit does not go on", M, "params.reuse == 2 and done != 3 {\n\t\t\t0", "params.reuse == 2 and done != 3 {\n\t\t\tdone"),
    ("reuse: the states of another reference go over", R, "old.anchor.re == next.anchor.re and old.anchor.im == next.anchor.im and ", ""),
    ("reuse: grids that do not meet share states", R, "aligned = view.scale.m == old.scale.m and finer.abs() <= 4 and whole(shift_x * 128) and whole(shift_y * 128)", "aligned = Bool.True"),
    ("reuse: the preview goes up where the drag goes down", R, "shift_y = half(picture.height) - Camera", "shift_y = half(picture.height) + Camera"),
    ("reuse: the new picture starts without the old one under it", R, "below = Render.lay_list!(gpu, Encoder.new({}), seen, next.view", "below = Render.lay_list!(gpu, Encoder.new({}), { ..seen, layers: [], main: None }, next.view"),
    ("render: passes get ever shorter on a busy GPU", R, "took > ms and before.chunk > chunk and took * 4 > before.took * 3", "Bool.False"),
    ("tile: it goes on from the last one", R, "chunk, if (part == First) 1 else 0)", "chunk, if (part == First) 0 else 0)"),
    ("tile: each piece starts again", R, "chunk, if (part == First) 1 else 0)", "chunk, if (part == First) 1 else 1)"),
    ("tile: it is one pixel off", R, "right = rect.x.to_i64() + half(rect.width)", "right = 1 + rect.x.to_i64() + half(rect.width)"),
    ("band: its pixels are those of the row below", R, "picture.view.limit + 1, picture.width * from)", "picture.view.limit + 1, picture.width * (from + 1))"),
    ("band: each starts with the first pixel", M, "Math.shallow(index.plus_wrap(inputs.params.at(0).fresh)", "Math.shallow(index"),
    ("band: its words are in the first rows", R, ".bind_at(to.words.id, from.to_u64() * row, rows.to_u64() * row)", ".bind_at(to.words.id, 0, rows.to_u64() * row)"),
    ("band: it stops one turn before the limit", R, "sources, picture.view.limit + 1, picture", "sources, picture.view.limit - 1, picture"),
    ("band: a window starts between two multiples of 256 bytes", R, "$rows = $rows // 2\n", "$rows = $rows // 4\n"),
    ("band: the last items get no workgroup", R, "x: (n.x + 63).div_trunc_by(64)", "x: n.x.div_trunc_by(64)"),
    ("band: a word is that of a pixel that goes on", M, "state: Math.NoDirect.({}) })\n\t\tMath.outcome(s.done, s.n)", "state: Math.NoDirect.({}) })\n\t\tMath.outcome(0, s.n)"),
    ("scene: a later layer is on top", M, "while $word == 0 and $k < 6 {", "while $k < 6 {"),
    ("scene: the second layer is not drawn", M, "} else if grid == 2 {", "} else if grid == 99 {"),
    ("scene: a picture shows unfinished pixels", M, "$word = Math.outcome(inputs.words.at(own.at * head.stride), inputs", "$word = Math.outcome(1 + inputs.words.at(own.at * head.stride) * 0, inputs"),
    ("reuse: the kept picture is the buffer of the next pass", R, "				keep!($picture, $times)\n", "				keep!({ ..$picture, room }, $times)\n"),
    ("glide: it takes a tenth of a second again", C, "decay(ms, 170)", "decay(ms, 45)"),
    ("glide: a frame takes its share, not an exponential one", C, "left = glide * decay(ms, 170)", "left = glide * 170 / (170 + ms)"),
    ("inertia: a rested pointer coasts", C, "time - last.time > 50 or ", ""),
    ("inertia: events of one moment give a velocity", C, "span < 10", "span < 0"),
    ("inertia: the parts of a pixel are lost", C, "{ rx: x - dx, ry: y - dy, vx, vy }", "{ rx: 0, ry: 0, vx, vy }"),
    ("inertia: it does not decay", C, "(vx, vy) = (f.vx * k, f.vy * k)", "(vx, vy) = (f.vx, f.vy)"),
    ("wide table: as wide as the view", C, "(Camera.plain_to - pixel.e).max(2).min(20)", "0"),
    ("wide table: no upper clamp", C, "(Camera.plain_to - pixel.e).max(2).min(20)", "(Camera.plain_to - pixel.e).max(2)"),
    ("wide table: it is dropped 6 octaves above the view", C, "need.times_pow2(22)", "need.times_pow2(6)"),
    ("wide table: a new one is not asked for early", C, "ending or !Camera.fits", "!Camera.fits"),
    ("wide table: asked for early where the table is soon unused", C, "table and pixel.e < Camera.plain_to - 2 and {", "table and {"),
    ("method: the table starts at 2^-53 again", C, "plain_to = -58", "plain_to = -52"),
    ("wide table: the orbit is kept where it does not serve", C, "if !Camera.holds(reference, view, height) {", "if Bool.False {"),
    ("levels: a view between two steps takes the finer level", L, "1.000001) 1 else 0", "1.000001) 0 else 0"),
    ("levels: the pointer does not move the levels ahead", L, "else (motion.x, motion.y)", "else (0, 0)"),
    ("levels: a center is off the lattice", L, ".plus(exact(0.5, 0, prec)).floor()", ".plus(exact(0.5, 0, prec))"),
    ("levels: a finer level gives points it does not have", L, "(n + (1.I64).shl_wrap(d) - 1).shr_wrap(d)", "n.shr_wrap(d)"),
    ("levels: the offset between two levels is lost", L, "to(b.x0, off.x, half_x), x1: to(b.x1, off.x, half_x)", "to(b.x0, 0, half_x), x1: to(b.x1, 0, half_x)"),
    ("levels: the ring is solved, not copied from the finer level", L, "if best.gain > 0 and (motion", "if best.gain > 1000000 and (motion"),
    ("levels: a level keeps a raised limit over the pixels of a lower one", L, "at.limit.min(finer.at.limit).min(", "at.limit.min("),
    ("levels: a level that moves loses its content", L, "Some(old) => projected(old, at, size)", "Some(_) => []"),
    ("levels: a level never moves", L, "(if (stays) old.at else ideal, Some(old))", "(old.at, Some(old))"),
    ("levels: nothing is drawn ahead of a zoom in", L, "if (low == 0) [{ j: to - 1, part: Whole }] else []", "[]"),
    ("levels: a zoom in draws for the view of now, not for its end", L, "then = Levels.bound(lat, screen, motion)\n\t\t(at, to)", "then = screen\n\t\t(at, to)"),
    ("levels: a zoom in starts with its finest pixels", L, "steps = [2.I64, 1, 0]", "steps = [0.I64]"),
    ("levels: a finer step of a zoom in takes the slot of a coarser one", L, ".keep_if(|j| j >= goal.j)", ".keep_if(|j| j < goal.j)"),
    ("levels: a zoom in draws strips for a pointer that moves", L, "close and fine(screen, 0) and r.width", "Bool.False and r.width"),
    ("levels: a zoom in has the time for every pixel", L, "if (fits(1)) 0 else if (fits(0.3125))", "if (fits(0)) 0 else if (fits(0.3125))"),
    ("levels: a tile that is being drawn hides a finer level", L, "levels.all(|l| grain(l, screen.view) > own * 0.999 or", "levels.all(|l| grain(l, screen.view) > 0 or"),
    ("orbit: a low tile needs more digits than its picture", C, "Camera.precision(pixel.times_pow2(12))", "Camera.precision(view.span)"),
    ("levels: the nearest level gives up its slot", L, "if (far > a.far and !wanted.contains(j))", "if ((a.far < 0 or far < a.far) and !wanted.contains(j))"),
    ("levels: coarser levels come before the slightly finer one", L, "\t\t1 - g\n", "\t\t15 - g\n"),
    ("levels: a tile is as large as what is missing", L, "out.concat(split(b, most))", "out.append(b)"),
    ("levels: tiles are not ordered by the pointer", L, "\t\t(to_view, to_point)\n", "\t\t(to_view, 0)\n"),
    ("levels: tiles are not ordered by the view", L, "\t\t(to_view, to_point)\n", "\t\t(0, to_point)\n"),
    ("levels: a coarse level counts as sharp", L, "if (g > most * 1.000001 or g < 0.06", "if (g > 1.0e9 or g < 0.06"),
    ("levels: what is below a cut is lost", L, "\t\t{ ..box, y0: o.y1 },\n", ""),
    ("levels: a level fills half a pixel more than it has", L, "(v.to_f64() - 0.5 - shift) / p.ratio", "(v.to_f64() + 0.5 - shift) / p.ratio"),
    ("levels: there is no coarse cover", L, "bare = if (Levels.covers(levels, screen, 16)) [] else [{ j: need", "bare = if (Bool.True) [] else [{ j: need"),
    ("smooth: one log is dropped", P, "Paint.log2(Paint.log2(size)) * 65536", "Paint.log2(size) * 65536"),
    ("smooth: the fraction is dropped", P, "n.plus_wrap(4).times_wrap(65536).minus_wrap(fraction)", "n.plus_wrap(4).times_wrap(65536).minus_wrap(fraction).bitwise_and(0xFFFF_0000)"),
    ("smooth: log2 takes the mantissa as linear", P, "(t + t * (1 - t) * p)", "(t + t * (1 - t) * p * 0)"),
    ("smooth: the F32 kernel escapes at 4", M, "if size > 256 {\n\t\t\t\t$size = size", "if size > 4 {\n\t\t\t\t$size = size"),
    ("smooth: the shallow kernel escapes at 4", M, "if size > 256 {\n\t\t\t\t$x = nx", "if size > 4 {\n\t\t\t\t$x = nx"),
    ("smooth: the F32 turns of the deep kernel escape at 4", M, "if size > 256 {\n\t\t\t\t\t\t$x = nx", "if size > 4 {\n\t\t\t\t\t\t$x = nx"),
    ("smooth: the floatexp turns of the deep kernel escape at 4", M, "size.e > 8 or (size.e == 8", "size.e > 2 or (size.e == 2"),
    ("palette: the phase loses the fraction", P, "word.bitwise_and(0x003F_FFFF).to_f32()", "word.bitwise_and(0x003F_0000).to_f32()"),
    ("palette: a count past the limit of the view keeps its colour", M, " and word.div_trunc_by(65536) <= limit", ""),
    ("palette: the period is half", P, "word.bitwise_and(0x003F_FFFF)", "word.bitwise_and(0x001F_FFFF)"),
    ("series: the kernel drops the cubic term", M, "ar = params.s3r * ur - params.s3i * ui + params.s2r", "ar = params.s2r"),
    ("series: the orbit index is one off", M, "$k = params.skip\n", "$k = params.skip.plus_wrap(1)\n"),
    ("series: the count starts at zero", M, "$n = params.skip\n", "$n = 0\n"),
    ("series: every pass starts again", M, "if start.n == 0 and params.skip > 0 {", "if params.skip > 0 {"),
    ("series: an entry holds for any view", S, " and FloatExp.order_relative_to(reach, radius) != After {", " {"),
    ("series: it drops 2^-14 of the step", S, "epsilon = 5.9604644775390625e-8", "epsilon = 6.103515625e-5"),
    ("series: the start is past the limit", S, "if n <= limit and ", "if "),
    ("series: the last entry is not the longest one", S, "var $at = list.len() // stride\n", "var $at = (list.len() // stride).min(4)\n"),
    ("series: an entry holds where the orbit is near zero", S, ".pow(0.3333333333333333).min(near)", ".pow(0.3333333333333333)"),
    ("series: an entry past the end of the orbit", S, "while $n + 2 < orbit.len() {", "while $n + 1 < orbit.len() {"),
    ("series: the second term takes the first power of the reach", S, "s2r: part(5, 2)", "s2r: part(5, 1)"),
    ("series: the job gives none", C, "series: Series.bytes(Series.entries(points))", "series: []"),
    ("series: the answer mixes the series and the table", C, "table: bytes.drop_first(12 + orbit + plain + series)", "table: bytes.drop_first(12 + orbit + plain)"),
    ("series: the render takes the reach of one pixel", R, "reach: Camera.reach(view.scale, picture.width, picture.height, picture.offset)", "reach: view.scale"),
    ("series: the render takes none", R, "series: if (perturb and !deep) series else []", "series: if (perturb and !deep) series.take_first(0) else []"),
    ("paint: no damping", P, "a1 = 1 - 0.7 * Paint.ramp(q, 0.0833, 0.3333)", "a1 = 1 - 0.0 * Paint.ramp(q, 0.0833, 0.3333)"),
    ("paint: damped to one grey", P, "a1 = 1 - 0.7 * Paint.ramp(q, 0.0833, 0.3333)", "a1 = 1 - Paint.ramp(q, 0.0833, 0.3333)"),
    ("paint: the light is from the lower right", P, "diffuse = (nx * -0.4804 + ny * -0.6005 + 0.6394) * unit", "diffuse = (nx * 0.4804 + ny * 0.6005 + 0.6394) * unit"),
    ("paint: no glow", P, "glow = 0.22 * near", "glow = 0 * near"),
    ("paint: no dither", P, "dither = (h.shr_zf_wrap(24).to_f32() - 127.5)", "dither = (h.shr_zf_wrap(32 - 1).to_f32() * 0)"),
    ("paint: an inside neighbour counts as its word", M, "if (Math.escaped(b, limit)) Math.rise(a, b) else 0", "if (b != 0) Math.rise(a, b) else 0"),
    ("paint: the slope is not over a surface pixel", M, "grain = params.ratio / $step.to_f32()", "grain = 1 / $step.to_f32()"),
    ("paint: a block is one pixel apart", M, "$step = if ($word == 0) 1 else head.block", "$step = 1"),
    ("paint: a stretched grid keeps the nearest word", M, "if params.ratio < 0.999 {", "if Bool.False {"),
    ("paint: the corners are taken for the ones across", M, "left.plus_wrap(apart), top)", "left, top.plus_wrap(apart))"),
    ("paint: a corner that is not finished counts", M, "Math.escaped(n2, head.limit) and Math.escaped(n3, head.limit) {", "Math.escaped(n2, head.limit) {"),
    ("paint: the neighbours of a block are those of the pixel", M, "$column = $column - $column.rem_by(head.block)\n", ""),
    ("paint: counts far apart are mixed", M, "min(d2.min(d3)).min(0) < 16 {", "min(d2.min(d3)).min(0) < 1000 {"),
    ("paint: the plain look reads between pixels", M, "if head.look == 0 or !Math.escaped($word, head.limit) {", "if !Math.escaped($word, head.limit) {"),
    ("level: a new picture does not take its pixels", M, "word != Math.inside {\n\t\t\t1", "word != Math.inside {\n\t\t\t0"),
    ("level: a pixel inside at a lower limit is taken", M, "} else if level.reuse == 1 {", "} else if level.reuse < 9 {"),
    ("levels: the kept picture is drawn again", L, "if mine.any(|l| l.slot >= budget.slots and serves(l)) {", "if Bool.False {"),
    ("levels: the slot of the kept picture is given up", L, "Levels.evict(levels.keep_if(|l| l.slot < slots), lat,", "Levels.evict(levels, lat,"),
    ("levels: a view that rests keeps the grain of 2", L, "bare.concat([{ j: need, part: Seen }, ", "bare.concat(["),
    ("levels: a tile for each side of a small ring", L, "tiles = if (area(around) <=", "tiles = if (area(around) * 0 >"),
    ("levels: any picture is on the lattice", L, "near.center_im == view.center_im and near.center_re == view.center_re", "near.scale == view.scale"),
    ("levels: a level 5 octaves finer is copied", L, "if d < 0 or d > 4 {", "if d < 0 or d > 20 {"),
    ("interior: the cardioid has no margin but a reach past it", M, "0.25 * y2 - 0.000001", "0.25 * y2 + 0.01"),
    ("interior: there is no cardioid test", M, "q * (q + x) < 0.25 * y2 - 0.000001 or ", ""),
    ("interior: there is no bulb test", M, " or d * d + y2 < 0.062499", ""),
    ("interior: the bulb is too large", M, "y2 < 0.062499", "y2 < 0.07"),
    ("interior: the F32 kernel does not test", M, "if start.n == 0 and Math.interior(cr, ci) {", "if start.n == 99 and Math.interior(cr, ci) {"),
    ("interior: the shallow kernel does not test", M, "if start.n == 0 and params.orbit_len > 1 and Math.interior", "if start.n == 99 and params.orbit_len > 1 and Math.interior"),
    ("interior: the shallow kernel tests dc alone", M, "Math.interior(center.re + dcr, center.im + dci)", "Math.interior(dcr, dci)"),
    ("interior: a proven pixel goes on at a higher limit", M, "return { done: 2, n: Math.inside, zi: 0, zr: 0 }", "return { done: 2, n: params.limit, zi: 0, zr: 0 }"),
    ("cycle: a z near the kept one counts", M, "if $zr == $sr and $zi == $si {", "if ($zr - $sr).abs() < 0.001 and ($zi - $si).abs() < 0.001 {"),
    ("cycle: it is not looked for", M, "if $zr == $sr and $zi == $si {", "if Bool.False {"),
    ("cycle: the kept value is never renewed", M, "if $lap == $span {", "if Bool.False {"),
    ("cycle: the span does not grow", M, "$span = $span.plus_wrap($span)", "$span = $span"),
    ("rest: the count of escaped pixels counts the unfinished", R, "var $mode = 2\n", "var $mode = 0\n"),
    ("rest: the count of the escaped words is that of the zeros", M, "v == params.mode.shr_zf_wrap(1) and first", "v == 0 and first"),
    ("rest: the limit does not grow", T, "limit.times_wrap(2).min", "limit.min"),
    ("rest: 4 times the limit of the depth is the most", T, "base.times_wrap(16)", "base.times_wrap(4)"),
    ("rest: a round goes on whatever it freed", T, "$going = Rest.worth(escaped.minus_wrap($escaped), pixels) and ", "$going = "),
    ("rest: there is no round", T, "var $going = Rest.worth(pixels - $escaped, pixels)", "var $going = Bool.False"),
    ("rest: a pan starts at the limit of the depth", T, "limit.max(view.limit.min(Rest.most(base)))", "limit"),
    ("rest: a grid of another pixel size counts", T, "if (view.scale == pixel) limit.max", "if (view.limit > 0) limit.max"),
    ("reuse: a pixel whose state is lost stays inside at a higher limit", M, "		} else if params.reuse == 2 and done != 3 {\n			0\n", "		} else if params.reuse == 2 {\n			done\n"),
    ("samples: all at the center of the pixel", X, "if (k == 0) { x: 0, y: 0 }", "if (k < 99) { x: 0, y: 0 }"),
    ("samples: more pixels count as flat", X, "(if (a > b) a - b else b - a) <= 16384", "(if (a > b) a - b else b - a) <= 163840"),
    ("samples: a pixel at the edge of the set is flat", X, "			a == b\n", "			b != 0\n"),
    ("samples: the row below does not count for flat", X, "while $k < 9 and $same {", "while $k < 6 and $same {"),
    ("samples: a flat pixel starts again", X, "		if !$same {\n", "		if word != 0 {\n"),
    ("samples: the sum has the last one only", X, "if (params.count == 0) { high: 0, low: 0 }", "if (params.count < 2) { high: 0, low: 0 }"),
    ("samples: the slope is lost", X, "cx: $cx * 0.5, cy: $cy * 0.5,", "cx: 0, cy: 0,"),
    ("samples: green loses its high bits", X, ".bitwise_or(g.shr_zf_wrap(11))", ""),
    ("samples: the second strip shows another one", X, "} else if strip == 1 {", "} else if strip == 9 {"),
    ("samples: a tile has no row more", X, "top = if (from == 0) 0 else from - 1", "top = from"),
    ("samples: a slow GPU takes them all", Y, "$wanted = Samples.wanted(now!() - start)", "$wanted = Samples.wanted((now!() - start) * 0)"),
    ("samples: a picture with no skips waits for a long one", Y, "Samples.hopeless(now!() - start,", "Samples.hopeless((now!() - start) * 0,"),
    ("samples: shown at the end only", Y, "if Samples.shows($count) {", "if $count == $wanted {"),
    ("samples: every tile is the first strip", Y, "picture.offset.y + (up + by.y)", "picture.offset.y + (up * 0 + by.y)"),
    ("samples: a tile ends after its first piece", Y, "while $left > 0 {", "while $left == begun.view.limit {"),
    ("samples: the light is not mixed in linear light", P, "b: Paint.encode(c.b) + dither", "b: c.b + dither"),
    ("check: it solves with the table and the series", H, "{ ..bytes, series: [], table: [] }", "bytes"),
    ("check: it solves with the series", H, "{ ..bytes, series: [], table: [] }", "{ ..bytes, table: [] }"),
    ("check: the rows are not moved", H, "[{ x: 0.00390625, y: 0.001953125 }, { x: -0.001953125, y: -0.00390625 }]", "[{ x: 0, y: 0 }, { x: 0, y: 0 }]"),
    ("check: every pixel counts as steady", H, "if !moved.all(|row| !apart(a, row.get(i) ?? 0, 4096)) {", "if Bool.False {"),
    ("check: a tenth of the pixels may be wrong", H, "t.bad.to_u64() * 200 > t.seen.to_u64()", "t.bad.to_u64() * 2 > t.seen.to_u64()"),
    ("check: a single pixel says wrong", H, "t.bad > 4 and ", "t.bad > 0 and "),
    ("check: it compares the row with itself", H, "moved: $solved.drop_first(1), shown, truth:", "moved: $solved.drop_first(1), shown: $solved.get(0) ?? shown, truth:"),
    ("check: the rows go on from what the tiles hold", H, "var $part = First\n", "var $part = Next\n"),
    ("check: a row ends after its first piece", H, "while $left > 0 {", "while $left == tile.view.limit {"),
    ("check: the series is no skip", H, "or (view.scale.e >= -60 and", "or (view.scale.e >= 60 and"),
    ("levels: a fast zoom out is as fine as a slow one", L, "if (fits(1)) 0 else if (fits(0.25))", "if (fits(0)) 0 else if (fits(0.25))"),
    ("levels: a fast zoom out is coarse on a quick GPU too", L, "if (fits(1)) 0 else if (fits(0.25))", "if (fits(1000)) 0 else if (fits(0.25))"),
    ("levels: a zoom out draws slivers", L, "waits = safe.is_empty()", "waits = Bool.False and safe.is_empty()"),
    ("levels: a zoom out draws for the view of now", L, "ahead = Levels.lead(motion, budget)", "ahead = 0"),
    ("levels: a zoom out draws no farther ahead when a tile shows late", L, "budget.wait.max(100) / 1000", "100.F64 / 1000"),
    ("levels: a piece takes the buffer of the level that the view needs", L, "else wanted.concat(held))", "else wanted)"),
    ("levels: the level that the view needs is that of now", L, "held = alone(lat, levels, soon)", "held = alone(lat, levels, screen)"),
    ("levels: the cover of a zoom out is a tile for each strip", L, "pixels // 24 else 0", "0.I64 else 0"),
    ("levels: a zoom out draws all fine strips as one tile", L, "motion.octaves > 0 and p.ratio < 0.26", "motion.octaves > 0"),
    ("levels: the cover of a zoom out is that of the view of now", L, "part: At(after(ahead + 0.75))", "part: Seen"),
    ("levels: a zoom out leaves the time it has", L, ".concat(lands).concat(finer)", ".concat(lands)"),
    ("levels: a frame leaves out a level that alone has a part of the view", L, "cost: if (hidden) -1 else total(left_by(all.drop_at(i)))", "cost: 0"),
    ("levels: a zoom out that begins skips the views on the way", L, ".concat(main).concat(between)", ".concat(main)"),
    ("levels: a zoom out draws ahead before it is safe", L, "goals = safe.concat(main)", "goals = main"),
    ("levels: a finer level does not go in with a tile", L, "from = if (best.gain > 0) Some(best.from) else None", "from = None"),
    ("levels: a tile of a level lays other rows than its own", L, "Some({ from: fresh.y0.to_u32_wrap(),", "Some({ from: 0,"),
    ("render: rows that are laid alone go to the top", R, "into, from.to_u64() * row, rows", "into, 0, rows"),
    ("levels: a zoom out draws the wrong side of the pointer", L, "center.with_precision(prec).minus(exact(p * (factor - 1)", "center.with_precision(prec).plus(exact(p * (factor - 1)"),
    ("levels: the level that a glide rests on is not drawn", L, "if left <= 0 or left > 0.1 {", "if left <= 0 or left > 0 {"),
]
root = os.path.join(".tmp", "mandelbrot-mutants")
# The core of this tree in place of the released one that the package names.
deps = subprocess.run(["scripts/source-deps.sh", "tests/mandelbrot/app.roc"], capture_output=True, text=True, check=True).stdout.split()


def roc_run(*args):
    done = subprocess.run([roc, *args], capture_output=True, text=True, timeout=200)
    # A crash says nothing about the mutant: the compiler can crash with more than one job (roc-lang/roc#14541).
    if "in the Roc compiler" not in done.stderr:
        return done
    return subprocess.run([roc, *args, "--jobs=1"], capture_output=True, text=True, timeout=200)


def verdict(name, f, old, new, work):
    for d in ["packages/mandelbrot", "packages/core", "tests/mandelbrot"]:
        shutil.copytree(d, os.path.join(work, d))
    path = os.path.join(work, f)
    text = open(path).read()
    if text.count(old) != 1:
        return "NOT APPLIED:"
    open(path, "w").write(text.replace(old, new))
    try:
        test = roc_run("test", "--specialize=yes", os.path.join(work, "packages/mandelbrot/main.roc"))
        out = test.stdout + test.stderr
        if test.returncode != 0 and ("✗ fail" in out or "crashed" in out):
            return "killed  "
        lib = os.path.join(work, "app.a")
        exe = os.path.join(work, "app")
        build = roc_run("build", "--specialize=yes", "--opt=speed", "--target=x64glibc", *deps, "--output=" + lib, os.path.join(work, "tests/mandelbrot/app.roc"))
        if build.returncode != 0:
            return "BROKEN " + build.stdout + build.stderr
        subprocess.run([zig, "build-exe", host, lib, "-lc", "-femit-bin=" + exe], check=True, timeout=200)
        run = subprocess.run([exe, "run"], capture_output=True, text=True, timeout=100)
        return "killed  " if run.returncode != 0 or "FAIL" in run.stdout else "SURVIVED"
    except subprocess.TimeoutExpired:
        return "TIMEOUT:"


def one(numbered):
    # A directory for each: the paths in the headers need the depth of the tree.
    work = os.path.join(root, str(numbered[0]))
    said = verdict(*numbered[1], work)
    shutil.rmtree(work, ignore_errors=True)
    print(said, numbered[1][0], flush=True)
    return said == "killed  "


shutil.rmtree(root, ignore_errors=True)
with concurrent.futures.ThreadPoolExecutor(4) as pool:
    killed = sum(pool.map(one, enumerate(muts)))
shutil.rmtree(root, ignore_errors=True)
print(f"mandelbrot mutants: {killed} of {len(muts)} killed")
sys.exit(0 if killed == len(muts) else 1)
