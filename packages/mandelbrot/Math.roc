import floatexp.FloatExp
import floatexp.Complex
import Paint

## The kernel functions. The generator app (tests/mandelbrot) translates each of them to the
## `.wgsl` text in `Kernels`, and `Cpu` calls the same function on the CPU. Each takes the
## index of one invocation and a record of buffers; a buffer is any value with an `at`
## method (`Cpu.Buf` here, `Wgsl.Buffer` in the generator). The records that are buffer
## items hold only F32, I32 and U32 fields, and a WGSL layout follows their field names in
## alphabetical order.
Math :: [].{

	## The state of one pixel of the F32 kernel: `z` and the iterations done. `done`: 0 runs, 1
	## left the disk `|z| <= 16` (then `n` is the field word, `Paint.field`, not the count), 2 reached the limit (a higher limit resumes it from this state),
	## 3 as 2, but its `z` is lost, so a higher limit starts it again. A pixel that a kernel proves to be
	## inside (`interior`, or a `z` that came back) is `done` 2 with `n` `inside`: no limit resumes it.
	DirectState : { done : U32, n : U32, zi : F32, zr : F32 }

	## The view of the F32 kernel: a grid of `width` by `height` pixels, `step` apart, whose
	## center is `off_x` pixels right of and `off_y` pixels above `c`. One dispatch runs at most
	## `chunk` iterations for a pixel, and only for the first pixel of each `block` by `block`
	## block (1: every pixel). `fresh` 1: every pixel starts at nothing, whatever its state says.
	DirectParams : { block : U32, chunk : U32, ci : F32, cr : F32, fresh : U32, height : U32, limit : U32, off_x : F32, off_y : F32, step : F32, width : U32 }

	## The state of one pixel of the perturbation kernel: `dz = (dzr + i dzi) * 2^dze`, the
	## iterations done `n` and the reference orbit index `k`. `done` and `n` as in `DirectState`.
	PerturbState : { done : U32, dze : I32, dzi : F32, dzr : F32, k : U32, n : U32 }

	## The view of the perturbation kernel: the pixel step is `step_m * 2^step_e`, the
	## grid center is `off_x` pixels right of and `off_y` pixels above the center of the reference
	## orbit of `orbit_len` points (0 when the orbit is of this view). `bla` is the number of
	## iterations that the table starts at (`Bla.starts`), 0 for no table. `block` and `fresh` as in `DirectParams`.
	## The series of `shallow` (`Series.Start`): a pixel starts at iteration `skip` (0: none) with
	## `s1 u + s2 u^2 + s3 u^3`, `u` its `dc` in units of `2^step_e` times `shrink`.
	PerturbParams : { bla : U32, block : U32, chunk : U32, fresh : U32, height : U32, limit : U32, off_x : F32, off_y : F32, orbit_len : U32, s1i : F32, s1r : F32, s2i : F32, s2r : F32, s3i : F32, s3r : F32, shrink : F32, skip : U32, step_e : I32, step_m : F32, width : U32 }

	## A point of the reference orbit in F32 (`Orbit.plain`); a part below `2^-126` is 0.
	PlainPoint : { im : F32, re : F32 }

	## One entry of the bilinear approximation table (`Bla`): `A = (are + i aim) * 2^ae`, `B`
	## likewise, and `r^2 = r2m * 2^r2e`.
	BlaEntry : { ae : I32, aim : F32, are : F32, be : I32, bim : F32, bre : F32, r2e : I32, r2m : F32 }

	## Where the pixels of a surface or of a new grid (`width` wide) are in a kept grid of
	## `grid_width` by `grid_height` pixels: pixel `x` is at `x * ratio + shift_x`, `y` likewise.
	## The grid holds states of `stride` words, the iteration count the word `n_word`, or it is a
	## layer of field words (`stride` 1). `block` above 1: a pixel of states with no outcome
	## takes the first pixel of its block. `look` (`colour`, `lay`): 0 the plain picture, each
	## word on its own; 1 the full look (`Paint.lit`, and the count between two pixels of a
	## stretched grid). `reuse` (`carry_direct`, `carry_perturb`): 0 no state, 1 the finished
	## ones, 2 all; for the layer there, 1 when its pixels inside the set count as finished.
	GridParams : { block : U32, grid_height : U32, grid_width : U32, limit : U32, look : U32, n_word : U32, ratio : F32, reuse : U32, shift_x : F32, shift_y : F32, stride : U32, width : U32 }

	## One level of the count of unfinished pixels: `len` items `stride` words apart, `mode`
	## 0 counts the zero words (of the first pixel of each `block` by `block` block of a grid
	## `width` wide), `mode` 1 adds them.
	ReduceParams : { block : U32, len : U32, mode : U32, stride : U32, width : U32 }

	## What a surface pixel shows of the kept grids (`look`).
	Shown : { around : Paint.Around, word : U32 }

	## A colour, each channel in [0, 1].
	Colour : { a : F32, b : F32, g : F32, r : F32 }

	## Whether `c` is well inside the main cardioid or the disk of period 2 about -1, where no `z`
	## leaves. The margin is over what `c` and the two tests lose in F32.
	interior : F32, F32 -> Bool
	interior = |cr, ci| {
		x = cr - 0.25
		y2 = ci * ci
		q = x * x + y2
		d = cr + 1
		q * (q + x) < 0.25 * y2 - 0.000001 or d * d + y2 < 0.062499
	}

	## `z' = z^2 + c` in F32, at most `chunk` turns, until `|z|^2 > 256` or `limit`. A new pixel
	## that is `interior` ends at once, and so does one whose `z` comes back to a value it had in
	## this dispatch: in F32 it repeats from there, so no limit would end it another way (Brent: the
	## kept value is renewed after 1, 2, 4 and so on turns).
	direct : U32, { params : q, state : p } -> Math.DirectState
		where [q.at : q, U32 -> Math.DirectParams, p.at : p, U32 -> Math.DirectState]
	direct = |index, inputs| {
		params = inputs.params.at(0)
		kept = inputs.state.at(index)
		start = if (params.fresh == 1) { done: 0, n: 0, zi: 0, zr: 0 } else kept
		x = index.rem_by(params.width)
		y = index.div_trunc_by(params.width)
		if start.done != 0 or x.rem_by(params.block) != 0 or y.rem_by(params.block) != 0 {
			return start
		}
		cr = params.cr + (x.to_f32() - params.width.to_f32() * 0.5 + 0.5 + params.off_x) * params.step
		ci = params.ci + (params.height.to_f32() * 0.5 - y.to_f32() - 0.5 + params.off_y) * params.step
		if start.n == 0 and Math.interior(cr, ci) {
			return { done: 2, n: Math.inside, zi: 0, zr: 0 }
		}
		var $sr = start.zr
		var $si = start.zi
		var $lap = 0.U32
		var $span = 1.U32
		var $zr = start.zr
		var $zi = start.zi
		var $n = start.n
		var $done = 0
		var $size = 0.F32
		var $turn = 0
		while $turn < params.chunk {
			if $n >= params.limit {
				$done = 2
				break
			}
			r = $zr * $zr - $zi * $zi + cr
			$zi = 2 * $zr * $zi + ci
			$zr = r
			$n = $n.plus_wrap(1)
			size = $zr * $zr + $zi * $zi
			if size > 256 {
				$size = size
				$done = 1
				break
			}
			if $zr == $sr and $zi == $si {
				$done = 2
				$n = Math.inside
				$zr = 0
				$zi = 0
				break
			}
			$lap = $lap.plus_wrap(1)
			if $lap == $span {
				$sr = $zr
				$si = $zi
				$span = $span.plus_wrap($span)
				$lap = 0
			}
			$turn = $turn.plus_wrap(1)
		}
		if $n >= params.limit and $done == 0 {
			$done = 2
		}
		{ done: $done, n: if ($done == 1) Paint.field($n, $size) else $n, zi: $zi, zr: $zr }
	}

	## Perturbation against the reference orbit `Z`: `dz' = (2 Z + dz) dz + dc`, with
	## Zhuoran rebasing (restart at `Z_0` when `|Z + dz| < |dz|` or the orbit ends), all in F32:
	## for a pixel of `2^-60` and more (`Camera.method` takes it down to `2^-58`), where no value
	## leaves the range of F32. `plain` is the orbit in F32 (`Orbit.plain`). No table: a new pixel
	## starts after the iterations of the series (`params.skip`). The states are those of `perturb`.
	shallow : U32, { params : q, plain : r, state : p } -> Math.PerturbState
		where [q.at : q, U32 -> Math.PerturbParams, r.at : r, U32 -> Math.PlainPoint, p.at : p, U32 -> Math.PerturbState]
	shallow = |index, inputs| {
		params = inputs.params.at(0)
		kept = inputs.state.at(index)
		start = if (params.fresh == 1) { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 } else kept
		x = index.rem_by(params.width)
		y = index.div_trunc_by(params.width)
		if start.done != 0 or x.rem_by(params.block) != 0 or y.rem_by(params.block) != 0 {
			return start
		}
		right = (x.to_f32() - params.width.to_f32() * 0.5 + 0.5 + params.off_x) * params.step_m
		up = (params.height.to_f32() * 0.5 - y.to_f32() - 0.5 + params.off_y) * params.step_m
		dcr = Math.plain(right, params.step_e)
		dci = Math.plain(up, params.step_e)
		# The second point of the orbit is its `c`.
		center = inputs.plain.at(1)
		if start.n == 0 and params.orbit_len > 1 and Math.interior(center.re + dcr, center.im + dci) {
			return { done: 2, dze: 0, dzi: 0, dzr: 0, k: 0, n: Math.inside }
		}
		last = params.orbit_len.minus_wrap(1)
		var $x = Math.plain(start.dzr, start.dze)
		var $y = Math.plain(start.dzi, start.dze)
		var $n = start.n
		var $k = start.k
		if start.n == 0 and params.skip > 0 {
			ur = right * params.shrink
			ui = up * params.shrink
			# ((s3 u + s2) u + s1) u
			ar = params.s3r * ur - params.s3i * ui + params.s2r
			ai = params.s3r * ui + params.s3i * ur + params.s2i
			br = ar * ur - ai * ui + params.s1r
			bi = ar * ui + ai * ur + params.s1i
			$x = br * ur - bi * ui
			$y = br * ui + bi * ur
			$n = params.skip
			$k = params.skip
		}
		end = params.limit.min($n.plus_wrap(params.chunk))
		var $z = inputs.plain.at($k)
		var $done = 0
		var $size = 0.F32
		while $n < end {
			r = $z.re + $z.re + $x
			i = $z.im + $z.im + $y
			nx = r * $x - i * $y + dcr
			ny = r * $y + i * $x + dci
			$k = $k.plus_wrap(1)
			$n = $n.plus_wrap(1)
			$z = inputs.plain.at($k)
			fr = $z.re + nx
			fi = $z.im + ny
			size = fr * fr + fi * fi
			if size > 256 {
				$x = nx
				$y = ny
				$size = size
				$done = 1
				break
			}
			if size < nx * nx + ny * ny or $k >= last {
				$x = fr
				$y = fi
				$k = 0
				$z = { im: 0, re: 0 }
			} else {
				$x = nx
				$y = ny
			}
		}
		if $done == 0 and $n >= params.limit {
			$done = 2
		}
		{ done: $done, dze: 0, dzi: $y, dzr: $x, k: $k, n: if ($done == 1) Paint.field($n, $size) else $n }
	}

	## `shallow` for every depth. `dz` may be far below the range of F32, so it is a floatexp;
	## but while a part of it is `2^-50` or more, the turns run in F32. There no square that
	## decides something is below `2^-100`: after the test for rebasing `|2 Z + dz| >= |dz|`, so
	## what F32 loses below `2^-126` is far under the last bit. With a table, a turn takes the
	## longest entry that starts at the orbit index and holds for `dz` (8 iterations or more),
	## else one iteration.
	perturb : U32, { orbit : o, params : q, plain : r, state : p, table : t } -> Math.PerturbState
		where [o.at : o, U32 -> Complex, q.at : q, U32 -> Math.PerturbParams, r.at : r, U32 -> Math.PlainPoint, p.at : p, U32 -> Math.PerturbState, t.at : t, U32 -> Math.BlaEntry]
	perturb = |index, inputs| {
		params = inputs.params.at(0)
		kept = inputs.state.at(index)
		start = if (params.fresh == 1) { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 } else kept
		x = index.rem_by(params.width)
		y = index.div_trunc_by(params.width)
		if start.done != 0 or x.rem_by(params.block) != 0 or y.rem_by(params.block) != 0 {
			return start
		}
		dc = Complex.from_parts({
			re: (x.to_f32() - params.width.to_f32() * 0.5 + 0.5 + params.off_x) * params.step_m,
			im: (params.height.to_f32() * 0.5 - y.to_f32() - 0.5 + params.off_y) * params.step_m,
			e: params.step_e,
		})
		dcr = Math.plain(dc.re, dc.e)
		dci = Math.plain(dc.im, dc.e)
		last = params.orbit_len.minus_wrap(1)
		# The orbit indices where an entry can start: `k - 1` a multiple of 8.
		mask = if (params.bla >= 8) 7.U32 else 0xFFFF_FFFF
		var $dz = Complex.from_parts({ re: start.dzr, im: start.dzi, e: start.dze })
		var $n = start.n
		var $k = start.k
		var $done = 0
		var $size = 0.F32
		var $turn = 0
		while $done == 0 and $turn < params.chunk and $n < params.limit {
			# The longest entry from `k`: up the levels while the next one still holds. No entry
			# holds for a `dz` of `2^-22` or more (`Bla.epsilon`, `|Z| <= 2`).
			var $skip = 0.U32
			var $entry = 0.U32
			from = $k.minus_wrap(1)
			if params.bla >= 8 and $k > 0 and ($dz.e < -22 or $dz.is_zero()) and from.bitwise_and(7) == 0 {
				size = $dz.norm_sq()
				var $len = 8.U32
				var $place = from.shr_zf_wrap(3)
				var $offset = 0.U32
				var $count = params.bla.shr_zf_wrap(3)
				while $count > 0 {
					if from.bitwise_and($len.minus_wrap(1)) != 0 or $place >= $count or $n.plus_wrap($len) > params.limit {
						break
					}
					at = $offset.plus_wrap($place)
					held = inputs.table.at(at)
					if !Math.below(size, { m: held.r2m, e: held.r2e }) {
						break
					}
					$skip = $len
					$entry = at
					$offset = $offset.plus_wrap($count)
					$count = $count.shr_zf_wrap(1)
					$len = $len.plus_wrap($len)
					$place = $place.shr_zf_wrap(1)
				}
			}
			if $skip == 0 and $dz.e >= -50 and !$dz.is_zero() {
				# F32 until the chunk ends, `dz` is too small, or an entry may hold.
				end = params.limit.min($n.plus_wrap(params.chunk.minus_wrap($turn)))
				before = $n
				var $x = Math.plain($dz.re, $dz.e)
				var $y = Math.plain($dz.im, $dz.e)
				var $z = inputs.plain.at($k)
				var $run = 1.U32
				while $run == 1 {
					r = $z.re + $z.re + $x
					i = $z.im + $z.im + $y
					nx = r * $x - i * $y + dcr
					ny = r * $y + i * $x + dci
					$k = $k.plus_wrap(1)
					$n = $n.plus_wrap(1)
					$z = inputs.plain.at($k)
					fr = $z.re + nx
					fi = $z.im + ny
					size = fr * fr + fi * fi
					if size > 256 {
						$x = nx
						$y = ny
						$size = size
						$done = 1
						break
					}
					if size < nx * nx + ny * ny or $k >= last {
						$x = fr
						$y = fi
						$k = 0
						$z = { im: 0, re: 0 }
					} else {
						$x = nx
						$y = ny
					}
					big = $x.abs().max($y.abs())
					if $n >= end or big < Math.least or (big < Math.wide and $k.minus_wrap(1).bitwise_and(mask) == 0) {
						$run = 0
					}
				}
				$dz = Complex.from_parts({ re: $x, im: $y, e: 0 })
				$turn = $turn.plus_wrap($n.minus_wrap(before))
			} else {
				if $skip > 0 {
					taken = inputs.table.at($entry)
					a = Complex.from_parts({ re: taken.are, im: taken.aim, e: taken.ae })
					b = Complex.from_parts({ re: taken.bre, im: taken.bim, e: taken.be })
					$dz = a.times($dz).plus(b.times(dc))
					$k = $k.plus_wrap($skip)
					$n = $n.plus_wrap($skip)
				} else {
					z = inputs.orbit.at($k)
					$dz = z.double().plus($dz).times($dz).plus(dc)
					$k = $k.plus_wrap(1)
					$n = $n.plus_wrap(1)
				}
				full = inputs.orbit.at($k).plus($dz)
				size = full.norm_sq()
				if size.e > 8 or (size.e == 8 and size.m > 1) {
					$size = Math.plain(size.m, size.e)
					$done = 1
				} else {
					if Math.below(size, $dz.norm_sq()) or $k >= last {
						$dz = full
						$k = 0
					}
					$turn = $turn.plus_wrap(1)
				}
			}
		}
		if $done == 0 and $n >= params.limit {
			$done = 2
		}
		{ done: $done, dze: $dz.e, dzi: $dz.im, dzr: $dz.re, k: $k, n: if ($done == 1) Paint.field($n, $size) else $n }
	}

	## The states of a new grid: a buffer of nothing, for the kernels that take a pixel from its start to
	## its end in one dispatch.
	NoDirect := {}.{
		at : NoDirect, U32 -> Math.DirectState
		at = |_, _| { done: 0, n: 0, zi: 0, zr: 0 }
	}

	NoPerturb := {}.{
		at : NoPerturb, U32 -> Math.PerturbState
		at = |_, _| { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }
	}

	## `direct` from the first iteration to the last (`params.chunk` past the limit): the field word of
	## the pixel (`outcome`) and no state. `params.fresh`: the pixel of invocation 0, so that a band has all else of
	## `params` from its picture, and each pixel the same bits whatever the bands are.
	whole_direct : U32, { params : q } -> U32
		where [q.at : q, U32 -> Math.DirectParams]
	whole_direct = |index, inputs| {
		s = Math.direct(index.plus_wrap(inputs.params.at(0).fresh), { params: inputs.params, state: Math.NoDirect.({}) })
		Math.outcome(s.done, s.n)
	}

	## `shallow` from the first iteration to the last.
	whole_shallow : U32, { params : q, plain : r } -> U32
		where [q.at : q, U32 -> Math.PerturbParams, r.at : r, U32 -> Math.PlainPoint]
	whole_shallow = |index, inputs| {
		s = Math.shallow(index.plus_wrap(inputs.params.at(0).fresh), { params: inputs.params, plain: inputs.plain, state: Math.NoPerturb.({}) })
		Math.outcome(s.done, s.n)
	}

	## `perturb` from the first iteration to the last.
	whole_perturb : U32, { orbit : o, params : q, plain : r, table : t } -> U32
		where [o.at : o, U32 -> Complex, q.at : q, U32 -> Math.PerturbParams, r.at : r, U32 -> Math.PlainPoint, t.at : t, U32 -> Math.BlaEntry]
	whole_perturb = |index, inputs| {
		s = Math.perturb(index.plus_wrap(inputs.params.at(0).fresh), { orbit: inputs.orbit, params: inputs.params, plain: inputs.plain, state: Math.NoPerturb.({}), table: inputs.table })
		Math.outcome(s.done, s.n)
	}

	## The smallest `dz` of an F32 turn of `perturb`, `2^-50`, and the bound of the table, `2^-22`.
	least : F32
	least = 8.881784197001252e-16

	wide : F32
	wide = 2.384185791015625e-7

	## `m * 2^e` in F32, 0 when it is too small for a normal one. `m` is below 2, `e` below 127.
	plain : F32, I32 -> F32
	plain = |m, e| if (e < -126) 0 else m * F32.from_bits((e + 127).to_u32_wrap().shl_wrap(23))

	## `a < b` for two values that are not negative (`FloatExp.order_relative_to` gives a tag, which
	## WGSL has not).
	below : FloatExp, FloatExp -> Bool
	below = |a, b| b.m != 0 and (a.m == 0 or a.e < b.e or (a.e == b.e and a.m < b.m))

	## The place of pixel `index` in the kept grid: the nearest state, and `hit` 0 outside the
	## grid, 1 near the state, 2 exactly on it (the same point of the plane).
	source : U32, Math.GridParams -> { at : U32, hit : U32 }
	source = |index, params| {
		x = index.rem_by(params.width).to_f32() * params.ratio + params.shift_x
		y = index.div_trunc_by(params.width).to_f32() * params.ratio + params.shift_y
		if x < -0.5 or y < -0.5 or x >= params.grid_width.to_f32() - 0.5 or y >= params.grid_height.to_f32() - 0.5 {
			{ at: 0, hit: 0 }
		} else {
			column = (x + 0.5).to_u32_wrap()
			row = (y + 0.5).to_u32_wrap()
			same = column.to_f32() == x and row.to_f32() == y
			{ at: row * params.grid_width + column, hit: if (same) 2 else 1 }
		}
	}

	## What a finished state shows: the field word of a pixel that left the disk, `inside` for a pixel that reached the
	## limit, 0 for an unfinished one.
	outcome : U32, U32 -> U32
	outcome = |done, n| if (done == 0) 0 else if (done == 1) n else Math.inside

	inside : U32
	inside = 0xFFFF_FFFF

	## Whether a word is that of a pixel that left the disk, within `limit`.
	escaped : U32, U32 -> Bool
	escaped = |word, limit| word != 0 and word != Math.inside and word.div_trunc_by(65536) <= limit

	## `b - a` of two field words, in iterations.
	rise : U32, U32 -> F32
	rise = |a, b| b.to_i32_wrap().minus_wrap(a.to_i32_wrap()).to_f32() * (1.0 / 65536.0)

	## `rise`, or 0 when `b` is inside the set, not finished or not there.
	climb : U32, U32, U32 -> F32
	climb = |a, b, limit| if (Math.escaped(b, limit)) Math.rise(a, b) else 0

	## The word of pixel (`x`, `y`) of a grid: a layer, or the picture (0), with the first pixel
	## of the block where its own has no outcome. 0 outside it.
	cell : a, b, c, d, e, w, U32, U32, U32, U32, U32, U32, I32, I32 -> U32
		where [a.at : a, U32 -> U32, b.at : b, U32 -> U32, c.at : c, U32 -> U32, d.at : d, U32 -> U32, e.at : e, U32 -> U32, w.at : w, U32 -> U32]
	cell = |layer1, layer2, layer3, layer4, layer5, words, grid, width, height, stride, n_word, block, x, y|
		if x < 0 or y < 0 or x >= width.to_i32_wrap() or y >= height.to_i32_wrap() {
			0
		} else {
			(across, down) = (x.to_u32_wrap(), y.to_u32_wrap())
			at = down * width + across
			if grid == 1 {
				layer1.at(at)
			} else if grid == 2 {
				layer2.at(at)
			} else if grid == 3 {
				layer3.at(at)
			} else if grid == 4 {
				layer4.at(at)
			} else if grid == 5 {
				layer5.at(at)
			} else {
				own = Math.outcome(words.at(at * stride), words.at(at * stride + n_word))
				if own == 0 and block > 1 {
					first = ((down - down.rem_by(block)) * width + across - across.rem_by(block)) * stride
					Math.outcome(words.at(first), words.at(first + n_word))
				} else {
					own
				}
			}
		}

	## What pixel `index` shows of the kept grids, `word`, and with `slope` how the count changes
	## about it (`Paint.Around`).
	##
	## The grids are the picture (`params` 0, its states in `words`) and up to five layers of
	## field words (`params` 1 to 5). The first one with something at the pixel nearest to the
	## place wins, the picture with the first pixel of the block too. A grid of no width shows
	## nothing. With `look` 1, where the grid is stretched over the surface (`ratio` below 1),
	## the word is the one between the four grid pixels about the place, while they are finished
	## and within 16 iterations of each other.
	##
	## The slope is that of the four neighbours in the same grid, one grid pixel away (a block
	## where the pixel shows the first one of its block, and about one pixel of the surface in a finer
	## grid, so that it looks as the picture of this view does), over one pixel of the surface. A
	## neighbour that is inside the set, not finished or not there counts as the pixel itself.
	##
	## The corners and the neighbours are read one after the other. One loop over all the grid
	## pixels, with tests of which one it is at, took about twice as long on a GPU. `cell` takes
	## the numbers of the grid one by one: the reify compiler cannot follow a buffer read in a
	## function that also reads two fields of a record, nor one three calls below the kernel.
	look : U32, { layer1 : a, layer2 : b, layer3 : c, layer4 : d, layer5 : e, params : q, words : w }, Bool -> Math.Shown
		where [a.at : a, U32 -> U32, b.at : b, U32 -> U32, c.at : c, U32 -> U32, d.at : d, U32 -> U32, e.at : e, U32 -> U32, q.at : q, U32 -> Math.GridParams, w.at : w, U32 -> U32]
	look = |index, inputs, slope| {
		head = inputs.params.at(0)
		# The nearest grid pixel, and how many grid pixels apart its neighbours are.
		own = Math.source(index, head)
		var $word = 0.U32
		var $column = 0.U32
		var $row = 0.U32
		var $step = 1.U32
		if own.hit != 0 {
			$column = own.at.rem_by(head.grid_width)
			$row = own.at.div_trunc_by(head.grid_width)
			$word = Math.outcome(inputs.words.at(own.at * head.stride), inputs.words.at(own.at * head.stride + head.n_word))
			if $word == 0 and head.block > 1 {
				# The neighbours of the block are counted from that first pixel.
				$column = $column - $column.rem_by(head.block)
				$row = $row - $row.rem_by(head.block)
				first = ($row * head.grid_width + $column) * head.stride
				$word = Math.outcome(inputs.words.at(first), inputs.words.at(first + head.n_word))
				$step = if ($word == 0) 1 else head.block
			}
		}
		# The grid that the pixel is from: 0 the picture, else a layer.
		var $grid = 0.U32
		var $k = 1.U32
		while $word == 0 and $k < 6 {
			params = inputs.params.at($k)
			place = Math.source(index, params)
			if place.hit != 0 {
				$column = place.at.rem_by(params.grid_width)
				$row = place.at.div_trunc_by(params.grid_width)
				$word = Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, $k, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, $column.to_i32_wrap(), $row.to_i32_wrap())
				$grid = $k
			}
			$k = $k.plus_wrap(1)
		}
		# The plain look needs the pixel only.
		if head.look == 0 or !Math.escaped($word, head.limit) {
			return { around: { cx: 0, cy: 0, steep: 0 }, word: $word }
		}
		word = $word
		grid = $grid
		params = inputs.params.at(grid)
		if params.ratio < 0.999 {
			# The place in grid pixels of `step`, which is above -1: the corner above left, and the parts of the way to the others.
			scale = 1 / $step.to_f32()
			gx = (index.rem_by(head.width).to_f32() * params.ratio + params.shift_x) * scale + 2
			gy = (index.div_trunc_by(head.width).to_f32() * params.ratio + params.shift_y) * scale + 2
			gc = gx.to_u32_wrap()
			gr = gy.to_u32_wrap()
			fx = gx - gc.to_f32()
			fy = gy - gr.to_f32()
			apart = $step.to_i32_wrap()
			left = gc.to_i32_wrap().minus_wrap(2).times_wrap(apart)
			top = gr.to_i32_wrap().minus_wrap(2).times_wrap(apart)
			n0 = Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, left, top)
			n1 = Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, left.plus_wrap(apart), top)
			n2 = Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, left, top.plus_wrap(apart))
			n3 = Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, left.plus_wrap(apart), top.plus_wrap(apart))
			if Math.escaped(n0, head.limit) and Math.escaped(n1, head.limit) and Math.escaped(n2, head.limit) and Math.escaped(n3, head.limit) {
				d0 = Math.rise(word, n0)
				d1 = Math.rise(word, n1)
				d2 = Math.rise(word, n2)
				d3 = Math.rise(word, n3)
				if d0.max(d1).max(d2.max(d3)).max(0) - d0.min(d1).min(d2.min(d3)).min(0) < 16 {
					sum = d0 * (1 - fx) * (1 - fy) + d1 * fx * (1 - fy) + d2 * (1 - fx) * fy + d3 * fx * fy
					# Rounded to 1/65536, by way of a number that is not negative.
					$word = word.plus_wrap((sum * 65536 + 2097152.5).to_u32_wrap()).minus_wrap(2097152)
				}
			}
		} else if $step == 1 and params.ratio >= 1.5 {
			$step = (params.ratio + 0.5).to_u32_wrap()
		}
		if !slope {
			return { around: { cx: 0, cy: 0, steep: 0 }, word: $word }
		}
		away = $step.to_i32_wrap()
		column = $column.to_i32_wrap()
		row = $row.to_i32_wrap()
		west = Math.climb(word, Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, column.minus_wrap(away), row), head.limit)
		east = Math.climb(word, Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, column.plus_wrap(away), row), head.limit)
		north = Math.climb(word, Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, column, row.minus_wrap(away)), head.limit)
		south = Math.climb(word, Math.cell(inputs.layer1, inputs.layer2, inputs.layer3, inputs.layer4, inputs.layer5, inputs.words, grid, params.grid_width, params.grid_height, params.stride, params.n_word, params.block, column, row.plus_wrap(away)), head.limit)
		sx = west.abs().max(east.abs())
		sy = north.abs().max(south.abs())
		# Per grid pixel, then per pixel of the surface.
		grain = params.ratio / $step.to_f32()
		{ around: { cx: (east - west) * 0.5 * grain, cy: (south - north) * 0.5 * grain, steep: (sx * sx + sy * sy).sqrt() * grain }, word: $word }
	}

	## What pixel `index` shows of the kept grids (`look`): a layer of field words on another grid.
	lay : U32, { layer1 : a, layer2 : b, layer3 : c, layer4 : d, layer5 : e, params : q, words : w } -> U32
		where [a.at : a, U32 -> U32, b.at : b, U32 -> U32, c.at : c, U32 -> U32, d.at : d, U32 -> U32, e.at : e, U32 -> U32, q.at : q, U32 -> Math.GridParams, w.at : w, U32 -> U32]
	lay = |index, inputs| Math.look(index, inputs, Bool.False).word

	## The state that a pixel of a new grid takes from the kept one: only on exactly the same
	## point. An unfinished state goes on where it was, and so does one that reached a lower
	## limit. With `reuse` 1 (another reference orbit, so `dz` and `k` mean nothing) only the
	## outcome of a finished pixel stays. A pixel that is not finished by that takes the outcome
	## of the layer (`words`, at `params` 1) on the same point, if that has one.
	carry_direct : U32, { params : q, state : p, words : w } -> Math.DirectState
		where [q.at : q, U32 -> Math.GridParams, p.at : p, U32 -> Math.DirectState, w.at : w, U32 -> U32]
	carry_direct = |index, inputs| {
		params = inputs.params.at(0)
		place = Math.source(index, params)
		old = inputs.state.at(place.at)
		kept = if (place.hit == 2) Math.carried(old.done, old.n, params) else 4
		level = inputs.params.at(1)
		there = Math.source(index, level)
		word = inputs.words.at(there.at)
		taken = if (there.hit == 2 and (kept == 0 or kept == 4)) Math.given(word, level) else 0
		if taken != 0 {
			{ done: taken, n: if (taken == 1) word else params.limit, zi: 0, zr: 0 }
		} else if kept == 4 {
			{ done: 0, n: 0, zi: 0, zr: 0 }
		} else {
			{ ..old, done: kept }
		}
	}

	carry_perturb : U32, { params : q, state : p, words : w } -> Math.PerturbState
		where [q.at : q, U32 -> Math.GridParams, p.at : p, U32 -> Math.PerturbState, w.at : w, U32 -> U32]
	carry_perturb = |index, inputs| {
		params = inputs.params.at(0)
		place = Math.source(index, params)
		old = inputs.state.at(place.at)
		kept = if (place.hit == 2) Math.carried(old.done, old.n, params) else 4
		level = inputs.params.at(1)
		there = Math.source(index, level)
		word = inputs.words.at(there.at)
		taken = if (there.hit == 2 and (kept == 0 or kept == 4)) Math.given(word, level) else 0
		if taken != 0 {
			{ done: taken, dze: 0, dzi: 0, dzr: 0, k: 0, n: if (taken == 1) word else params.limit }
		} else if kept == 4 {
			{ done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }
		} else {
			{ ..old, done: kept }
		}
	}

	## The `done` that a field word of a layer gives a new state: 1 for a pixel that left the
	## disk, 3 for one inside the set where the layer has the limit of the new grid (`reuse` 1),
	## 0 for nothing.
	given : U32, Math.GridParams -> U32
	given = |word, level|
		if word == 0 {
			0
		} else if word != Math.inside {
			1
		} else if level.reuse == 1 {
			3
		} else {
			0
		}

	## The `done` of a state in the new grid; 4 when the pixel starts again.
	carried : U32, U32, Math.GridParams -> U32
	carried = |done, n, params|
		if params.reuse == 0 {
			4
		} else if done == 1 {
			1
		} else if done != 0 and n >= params.limit {
			if (params.reuse == 2) done else 3
		} else if params.reuse == 2 and done != 3 {
			0
		} else {
			4
		}

	## The colour of one surface pixel: black for a pixel inside the set or with nothing to
	## show (`lay`), else that of its field word: on its own (`look` 0, `Paint.shade`), or with
	## what its neighbours in the same grid say (`Paint.lit`). Black too for a count past the
	## limit of the view: a pixel that a zoom out keeps, which a new picture finds inside. (The
	## whole part of a word is at most the iteration where it left the disk.)
	colour : U32, { layer1 : a, layer2 : b, layer3 : c, layer4 : d, layer5 : e, params : q, words : w } -> Math.Colour
		where [a.at : a, U32 -> U32, b.at : b, U32 -> U32, c.at : c, U32 -> U32, d.at : d, U32 -> U32, e.at : e, U32 -> U32, q.at : q, U32 -> Math.GridParams, w.at : w, U32 -> U32]
	colour = |index, inputs| {
		head = inputs.params.at(0)
		Math.tint(index, head, Math.look(index, inputs, head.look == 1))
	}

	## The colour of pixel `index` that shows `shown`.
	tint : U32, Math.GridParams, Math.Shown -> Math.Colour
	tint = |index, head, shown| {
		if !Math.escaped(shown.word, head.limit) {
			return { a: 1, b: 0, g: 0, r: 0 }
		}
		if head.look == 0 {
			return Paint.shade(shown.word)
		}
		Paint.lit(shown.word, index, shown.around)
	}

	## A sum of 16 items: the count of the zero words (`mode` 0), their sum (1), or the count of the
	## words that are 1 (2). The items are as far apart as there are sums, so invocations that are
	## neighbours read words that are: with 16 words in a row each, every read of the states missed the
	## cache of the GPU, and the count took 2.5 times as long.
	reduce : U32, { params : q, words : w } -> U32
		where [q.at : q, U32 -> Math.ReduceParams, w.at : w, U32 -> U32]
	reduce = |index, inputs| {
		params = inputs.params.at(0)
		sums = params.len.plus_wrap(15).div_trunc_by(16)
		var $total = 0
		for j in 0.U32..<16 {
			item = index + j * sums
			if item < params.len {
				v = inputs.words.at(item * params.stride)
				first = params.block <= 1 or (item.rem_by(params.width).rem_by(params.block) == 0 and item.div_trunc_by(params.width).rem_by(params.block) == 0)
				add = if (params.mode == 1) v else if (v == params.mode.shr_zf_wrap(1) and first) 1 else 0
				$total = $total.plus_wrap(add)
			}
		}
		$total
	}
}
