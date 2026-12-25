import floatexp.FloatExp
import floatexp.Complex
import Math

## The bilinear approximation table of a reference orbit: over `l` iterations from orbit
## index `m`, `dz' = A dz + B dc` for every `dz` with `|dz| < r`, so `Math.perturb` takes the
## `l` iterations in one step. The table is bytes in and bytes out (`job`), so that a
## `core.Worker` job can build it.
Bla :: [].{

	## One step: `A`, `B` and `r`.
	Step : { a : Complex, b : Complex, r : FloatExp }

	## The relative error that a step drops: `dz^2` against `2 Z dz`, for an `F32` mantissa.
	epsilon : FloatExp
	epsilon = { m: 1, e: -24 }

	## The largest `|dc|` of a grid of `width` by `height` pixels around the reference, with
	## one more block of `margin` pixels for a coarse grid.
	radius : FloatExp, U32, U32, U32 -> FloatExp
	radius = |pixel, width, height, margin| {
		w = (width + margin).to_f32()
		h = (height + margin).to_f32()
		pixel.times(FloatExp.from_f32((w * w + h * h).sqrt() * 0.5))
	}

	## The number of iterations from an orbit index that the table of an orbit of `orbit_len`
	## points starts at: the indices 1 to `orbit_len - 2`.
	starts : U64 -> U64
	starts = |orbit_len| if (orbit_len < 3) 0 else orbit_len - 2

	## The number of entries of all levels, for `n` starts.
	entries : U64 -> U64
	entries = |n| {
		var $level = n
		var $total = 0
		while $level > 0 {
			$total = $total + $level
			$level = $level // 2
		}
		$total
	}

	## The levels of the table, level after level: entry `j` of level `v` is the `2^v`
	## iterations from index `1 + j * 2^v`. A level holds half the entries of the one before.
	steps : List(Complex), FloatExp -> List(Bla.Step)
	steps = |orbit, dc| {
		one = Complex.from_parts({ re: 1, im: 0, e: 0 })
		var $level = []
		for i in 0.U64..<Bla.starts(orbit.len()) {
			a = (orbit.get(i + 1) ?? Complex.zero).double()
			$level = $level.append({ a, b: one, r: Bla.epsilon.times(root(a.norm_sq())) })
		}
		var $out = $level
		while $level.len() > 1 {
			var $next = []
			for j in 0.U64..<($level.len() // 2) {
				x = $level.get(j * 2) ?? no_step
				y = $level.get(j * 2 + 1) ?? no_step
				$next = $next.append(Bla.merge(x, y, dc))
			}
			$out = $out.concat($next)
			$level = $next
		}
		$out
	}

	## `x` then `y`: `A = Ay Ax`, `B = Ay Bx + By`, and `dz` must hold in `x`, and leave it in
	## the range of `y`: `r = min(rx, (ry - |Bx| |dc|) / |Ax|)`, not below 0.
	merge : Bla.Step, Bla.Step, FloatExp -> Bla.Step
	merge = |x, y, dc| {
		size = root(x.a.norm_sq())
		room = y.r.minus(root(x.b.norm_sq()).times(dc))
		r =
			if room.m <= 0 or size.m == 0 {
				FloatExp.zero
			} else {
				q = FloatExp.from_parts({ m: room.m / size.m, e: room.e - size.e })
				if (Math.below(q, x.r)) q else x.r
			}
		{ a: y.a.times(x.a), b: y.a.times(x.b).plus(y.b), r }
	}

	## The entries that `table` holds, for `n` starts: the levels of 8 iterations and more. The
	## shorter ones cost a test each and save next to nothing.
	stored : U64 -> U64
	stored = |n| Bla.entries(n // 8)

	## The table buffer of `Kernels.perturb`: 32 bytes a step, the words of `Math.BlaEntry`.
	bytes : List(Bla.Step) -> List(U8)
	bytes = |list| list.fold(
		List.with_capacity(list.len() * 32),
		|out, s| {
			r2 = s.r.square()
			a = word(word(word(out, s.a.e.to_u32_wrap()), s.a.im.to_bits()), s.a.re.to_bits())
			b = word(word(word(a, s.b.e.to_u32_wrap()), s.b.im.to_bits()), s.b.re.to_bits())
			word(word(b, r2.e.to_u32_wrap()), r2.m.to_bits())
		},
	)

	## The table bytes of the orbit bytes of `Orbit.reference`, for pixels within `dc` of the
	## reference: the levels of 8 iterations and more (`stored`), empty for a short orbit.
	table : List(U8), FloatExp -> List(U8)
	table = |orbit, dc| {
		n = Bla.starts(orbit.len() // 12)
		Bla.bytes(Bla.steps(points_of(orbit), dc).drop_first(Bla.entries(n) - Bla.stored(n)))
	}

	## The input of `job`: the radius `dc` (`e`, `m`), then the orbit bytes.
	input : List(U8), FloatExp -> List(U8)
	input = |orbit, dc| word(word([], dc.e.to_u32_wrap()), dc.m.to_bits()).concat(orbit)

	## `table` as bytes in and bytes out, for `core.Worker.job`.
	job : List(U8) -> List(U8)
	job = |request| {
		e = word_at(request, 0).to_i32_wrap()
		m = F32.from_bits(word_at(request, 4))
		Bla.table(request.drop_first(8), { m, e })
	}
}

no_step : Bla.Step
no_step = { a: Complex.zero, b: Complex.zero, r: FloatExp.zero }

# The square root of a value that is not negative.
root : FloatExp -> FloatExp
root = |x|
	if x.m == 0 {
		x
	} else {
		odd = x.e.rem_by(2) != 0
		m = if (odd) x.m * 2 else x.m
		e = if (odd) x.e - 1 else x.e
		FloatExp.from_parts({ m: m.sqrt(), e: e.div_trunc_by(2) })
	}

word : List(U8), U32 -> List(U8)
word = |out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

word_at : List(U8), U64 -> U32
word_at = |bytes, at| {
	byte = |k| (bytes.get(at + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
	byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3))
}

# The orbit points of orbit bytes: `e`, `im`, `re`.
points_of : List(U8) -> List(Complex)
points_of = |orbit| {
	var $out = []
	for i in 0.U64..<(orbit.len() // 12) {
		point : Complex
		point = { re: F32.from_bits(word_at(orbit, i * 12 + 8)), im: F32.from_bits(word_at(orbit, i * 12 + 4)), e: word_at(orbit, i * 12).to_i32_wrap() }
		$out = $out.append(point)
	}
	$out
}

expect root(FloatExp.from_f32(9)) == FloatExp.from_f32(3) and root({ m: 1, e: -102 }) == { m: 1, e: -51 }

expect Bla.entries(0) == 0 and Bla.entries(4) == 7 and Bla.entries(5) == 8

expect Bla.starts(2) == 0 and Bla.starts(3) == 1 and Bla.starts(10) == 8

# The orbit of `i`: 0, i, -1+i, -i, -1+i, -i, so 4 starts, then levels of 2 and 1.
expect {
	at = |re, im| Complex.from_f64(re, im)
	orbit = [at(0, 0), at(0, 1), at(-1, 1), at(0, -1), at(-1, 1), at(0, -1)]
	steps = Bla.steps(orbit, FloatExp.from_f64(1.0e-30))
	two = steps.get(4) ?? no_step
	# A = (2 Z_2) (2 Z_1) = (-2+2i)(2i) = -4 - 4i; B = 2 Z_2 + 1 = -1 + 2i.
	steps.len() == 7 and two.a == at(-4, -4) and two.b == at(-1, 2) and two.r.m > 0 and two.r.e == -24
}

# A reference point at zero allows no step.
expect {
	at = |re| Complex.from_f64(re, 0)
	steps = Bla.steps([at(0), at(-1), at(0), at(-1)], FloatExp.from_f64(1.0e-30))
	(steps.get(1) ?? no_step).r == FloatExp.zero and (steps.get(2) ?? no_step).r == FloatExp.zero
}
