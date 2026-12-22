import floatexp.FloatExp
import floatexp.Complex

## The kernel functions. The generator app (tests/mandelbrot) translates each of them to the
## `.wgsl` text in `Kernels`, and `Cpu` calls the same function on the CPU. Each takes the
## index of one invocation and a record of buffers; a buffer is any value with an `at`
## method (`Cpu.Buf` here, `Wgsl.Buffer` in the generator). The records that are buffer
## items hold only F32, I32 and U32 fields, and a WGSL layout follows their field names in
## alphabetical order.
Math :: [].{

	## The state of one pixel of the F32 kernel: `z` and the iterations done.
	DirectState : { done : U32, n : U32, zi : F32, zr : F32 }

	## The view of the F32 kernel: a grid of `width` by `height` pixels around `c`, `step`
	## apart. One dispatch runs at most `chunk` iterations for a pixel.
	DirectParams : { chunk : U32, ci : F32, cr : F32, height : U32, limit : U32, step : F32, width : U32 }

	## The state of one pixel of the perturbation kernel: `dz = (dzr + i dzi) * 2^dze`, the
	## iterations done `n` and the reference orbit index `k`.
	PerturbState : { done : U32, dze : I32, dzi : F32, dzr : F32, k : U32, n : U32 }

	## The view of the perturbation kernel: the pixel step is `step_m * 2^step_e`, the
	## grid center is `off_x` pixels right of and `off_y` pixels above the center of the reference
	## orbit of `orbit_len` points (0 when the orbit is of this view). `bla` is the number of
	## level 0 entries of the table (`Bla.starts`), 0 for no table.
	PerturbParams : { bla : U32, chunk : U32, height : U32, limit : U32, off_x : F32, off_y : F32, orbit_len : U32, step_e : I32, step_m : F32, width : U32 }

	## One entry of the bilinear approximation table (`Bla`): `A = (are + i aim) * 2^ae`, `B`
	## likewise, and `r^2 = r2m * 2^r2e`.
	BlaEntry : { ae : I32, aim : F32, are : F32, be : I32, bim : F32, bre : F32, r2e : I32, r2m : F32 }

	## The view of the colour kernel: the state words of a grid `grid_width` wide, `stride`
	## words per pixel, the count at word `n_word`; a pixel of the surface (`width` wide)
	## shows the grid pixel of its `scale` by `scale` block.
	ColourParams : { grid_width : U32, limit : U32, n_word : U32, scale : U32, stride : U32, width : U32 }

	## One level of the count of unfinished pixels: `len` items `stride` words apart, `mode`
	## 0 counts the zero words, `mode` 1 adds them.
	ReduceParams : { len : U32, mode : U32, stride : U32 }

	## A colour, each channel in [0, 1].
	Colour : { a : F32, b : F32, g : F32, r : F32 }

	## `z' = z^2 + c` in F32, at most `chunk` turns, until `|z|^2 > 4` or `limit`.
	direct : U32, { params : q, state : p } -> Math.DirectState
		where [q.at : q, U32 -> Math.DirectParams, p.at : p, U32 -> Math.DirectState]
	direct = |index, inputs| {
		params = inputs.params.at(0)
		start = inputs.state.at(index)
		if start.done == 1 {
			return start
		}
		x = index.rem_by(params.width)
		y = index.div_trunc_by(params.width)
		cr = params.cr + (x.to_f32() - params.width.to_f32() * 0.5 + 0.5) * params.step
		ci = params.ci + (params.height.to_f32() * 0.5 - y.to_f32() - 0.5) * params.step
		var $zr = start.zr
		var $zi = start.zi
		var $n = start.n
		var $done = 0
		var $turn = 0
		while $turn < params.chunk {
			if $n >= params.limit {
				$done = 1
				break
			}
			r = $zr * $zr - $zi * $zi + cr
			$zi = 2 * $zr * $zi + ci
			$zr = r
			$n = $n.plus_wrap(1)
			if $zr * $zr + $zi * $zi > 4 {
				$done = 1
				break
			}
			$turn = $turn.plus_wrap(1)
		}
		if $n >= params.limit {
			$done = 1
		}
		{ done: $done, n: $n, zi: $zi, zr: $zr }
	}

	## Perturbation against the reference orbit `Z`: `dz' = (2 Z + dz) dz + dc`, with
	## Zhuoran rebasing (restart at `Z_0` when `|Z + dz| < |dz|` or the orbit ends), in
	## floatexp, so `dz` may be far below the range of F32. With a table, a turn takes the
	## longest entry that starts at the orbit index and holds for `dz` (2 iterations or more),
	## else one iteration.
	perturb : U32, { orbit : o, params : q, state : p, table : t } -> Math.PerturbState
		where [o.at : o, U32 -> Complex, q.at : q, U32 -> Math.PerturbParams, p.at : p, U32 -> Math.PerturbState, t.at : t, U32 -> Math.BlaEntry]
	perturb = |index, inputs| {
		params = inputs.params.at(0)
		start = inputs.state.at(index)
		if start.done == 1 {
			return start
		}
		x = index.rem_by(params.width)
		y = index.div_trunc_by(params.width)
		dc = Complex.from_parts({
			re: (x.to_f32() - params.width.to_f32() * 0.5 + 0.5 + params.off_x) * params.step_m,
			im: (params.height.to_f32() * 0.5 - y.to_f32() - 0.5 + params.off_y) * params.step_m,
			e: params.step_e,
		})
		var $dz = Complex.from_parts({ re: start.dzr, im: start.dzi, e: start.dze })
		var $n = start.n
		var $k = start.k
		var $done = 0
		var $turn = 0
		while $turn < params.chunk {
			if $n >= params.limit {
				$done = 1
				break
			}
			# The longest entry from `k`: up the levels while the next one still holds.
			var $skip = 0.U32
			var $entry = 0.U32
			if params.bla > 0 and $k > 0 {
				size = $dz.norm_sq()
				from = $k.minus_wrap(1)
				var $len = 1.U32
				var $offset = 0.U32
				var $count = params.bla
				while $count > 0 {
					if from.rem_by($len) != 0 or from.div_trunc_by($len) >= $count or $n.plus_wrap($len) > params.limit {
						break
					}
					at = $offset.plus_wrap(from.div_trunc_by($len))
					held = inputs.table.at(at)
					if !Math.below(size, { m: held.r2m, e: held.r2e }) {
						break
					}
					$skip = $len
					$entry = at
					$offset = $offset.plus_wrap($count)
					$count = $count.div_trunc_by(2)
					$len = $len.times_wrap(2)
				}
			}
			if $skip > 1 {
				taken = inputs.table.at($entry)
				a = Complex.from_parts({ re: taken.are, im: taken.aim, e: taken.ae })
				b = Complex.from_parts({ re: taken.bre, im: taken.bim, e: taken.be })
				$dz = a.mul($dz).add(b.mul(dc))
				$k = $k.plus_wrap($skip)
				$n = $n.plus_wrap($skip)
			} else {
				z = inputs.orbit.at($k)
				$dz = z.double().add($dz).mul($dz).add(dc)
				$k = $k.plus_wrap(1)
				$n = $n.plus_wrap(1)
			}
			full = inputs.orbit.at($k).add($dz)
			size = full.norm_sq()
			if size.e > 2 or (size.e == 2 and size.m > 1) {
				$done = 1
				break
			}
			if Math.below(size, $dz.norm_sq()) or $k.plus_wrap(1) >= params.orbit_len {
				$dz = full
				$k = 0
			}
			$turn = $turn.plus_wrap(1)
		}
		if $n >= params.limit {
			$done = 1
		}
		{ done: $done, dze: $dz.e, dzi: $dz.im, dzr: $dz.re, k: $k, n: $n }
	}

	## `a < b` for two values that are not negative (`FloatExp.compare` gives a tag, which
	## WGSL has not).
	below : FloatExp, FloatExp -> Bool
	below = |a, b| b.m != 0 and (a.m == 0 or a.e < b.e or (a.e == b.e and a.m < b.m))

	## The colour of one surface pixel: black for a pixel inside the set or not done, else a
	## smooth ramp over the iteration count.
	colour : U32, { params : q, words : w } -> Math.Colour
		where [q.at : q, U32 -> Math.ColourParams, w.at : w, U32 -> U32]
	colour = |index, inputs| {
		params = inputs.params.at(0)
		x = index.rem_by(params.width).div_trunc_by(params.scale)
		y = index.div_trunc_by(params.width).div_trunc_by(params.scale)
		base = (y * params.grid_width + x) * params.stride
		done = inputs.words.at(base)
		n = inputs.words.at(base + params.n_word)
		if done == 0 or n >= params.limit {
			{ a: 1, b: 0, g: 0, r: 0 }
		} else {
			t = (n.to_f32() / params.limit.to_f32()).sqrt()
			{
				a: 1,
				b: 0.5 - 0.5 * (t * 9.424778).cos(),
				g: 0.5 - 0.5 * (t * 6.2831855).cos(),
				r: 0.5 - 0.5 * (t * 3.1415927).cos(),
			}
		}
	}

	## One block of 16 items of a sum: the count of the zero words (`mode` 0), or their sum.
	reduce : U32, { params : q, words : w } -> U32
		where [q.at : q, U32 -> Math.ReduceParams, w.at : w, U32 -> U32]
	reduce = |index, inputs| {
		params = inputs.params.at(0)
		var $total = 0
		for j in 0.U32..<16 {
			item = index * 16 + j
			if item < params.len {
				v = inputs.words.at(item * params.stride)
				add = if (params.mode == 1) v else if (v == 0) 1 else 0
				$total = $total.plus_wrap(add)
			}
		}
		$total
	}
}
