import bigfloat.BigFloat
import floatexp.FloatExp
import floatexp.Complex
import Math

## The reference orbit of a view, in the precision of its center, rounded to floatexp: the
## input of the perturbation kernel. It runs on a worker or in a task.
Orbit :: [].{

	## A view: the center, the size of one pixel, and the iteration limit. A zoom makes
	## `scale` smaller and the center more precise (`BigFloat.limbs_for_digits`).
	View : { center_im : BigFloat, center_re : BigFloat, limit : U32, scale : FloatExp }

	## `Z_0 = 0`, `Z_{n+1} = Z_n^2 + C` for the center `C`, to the first point outside
	## `|Z| <= 2` or `limit + 1` points; at least two points.
	##
	## A `dz` is a product of the points before it, so their relative rounding errors add up. An
	## orbit near a cycle has the same ones over and over: rounded to the nearest, the sum grows
	## with the iterations, to a quarter of a pixel at the edge of a view after 13000 of them. So
	## each point is rounded to take back the sum so far (`near`), which then stays at a few `2^-24`.
	##
	## The step is `BigFloat.complex_square_plus`. For a center on the real axis, where the products with
	## the zero imaginary part cost nothing one by one, it is `apart`.
	points : Orbit.View -> List(Complex)
	points = |view| {
		c = { im: view.center_im, re: view.center_re }
		if (c.im.is_zero()) walk(view, |z| apart(z, c)) else walk(view, |z| BigFloat.complex_square_plus(z, c))
	}

	## The points as the orbit buffer of `Kernels.perturb`: 12 bytes each, the words `e`,
	## `im`, `re`.
	bytes : List(Complex) -> List(U8)
	bytes = |orbit| orbit.fold(
		List.with_capacity(orbit.len() * 12),
		|out, z| word(word(word(out, z.e.to_u32_wrap()), z.im.to_bits()), z.re.to_bits()),
	)

	## The orbit bytes in F32, the second orbit buffer of `Kernels.perturb`: 8 bytes a point, the
	## words `im`, `re`. A part below `2^-126` is 0.
	plain : List(U8) -> List(U8)
	plain = |orbit| {
		points_len = Orbit.count(orbit)
		var $out = List.with_capacity(points_len * 8)
		for i in 0.U64..<points_len {
			e = word_at(orbit, i * 12).to_i32_wrap()
			part = |at| Math.plain(F32.from_bits(word_at(orbit, i * 12 + at)), e).to_bits()
			$out = word(word($out, part(4)), part(8))
		}
		$out
	}

	## The number of points of orbit bytes.
	count : List(U8) -> U64
	count = |orbit| orbit.len() // 12

	## `bytes(points(view))`.
	reference : Orbit.View -> List(U8)
	reference = |view| Orbit.bytes(Orbit.points(view))
}

Pair : { re : F64, im : F64 }

Point : { im : BigFloat, re : BigFloat }

# `Orbit.points` with the step `next`.
walk : Orbit.View, (Point -> Point) -> List(Complex)
walk = |view, next| {
	prec = view.center_re.precision().max(view.center_im.precision())
	four = BigFloat.from_u64(4, prec)
	var $z = { im: BigFloat.zero(prec), re: BigFloat.zero(prec) }
	var $out = [Complex.zero]
	var $off = { re: 0.0.F64, im: 0.0.F64 }
	var $n = 0.U32
	while $n < view.limit.max(1) {
		$z = next($z)
		point = near($z.re, $z.im, $off)
		$out = $out.append(point.z)
		$off = point.off
		# The F64 values tell `|Z|^2` to a few `2^-53`; the precise squares are for what is nearer to 4.
		if point.size > 3.999999999999 and (point.size > 4.000000000001 or $z.re.square().plus($z.im.square()).order_relative_to(four) == After) {
			break
		}
		$n = $n + 1
	}
	$out
}

# `z^2 + c` with the operations one by one.
apart : Point, Point -> Point
apart = |z, c| { im: z.re.times(z.im).times_pow2(1).plus(c.im), re: z.re.square().minus(z.im.square()).plus(c.re) }

# The point `re + i im` in F32, and the sum of the relative errors with that of the point: `off` is
# the sum before it. A point below the range of F64 is the nearest one. `size` is `|re + i im|^2`.
near : BigFloat, BigFloat, Pair -> { off : Pair, size : F64, z : Complex }
near = |re, im, off| {
	(x, y) = (re.to_f64(), im.to_f64())
	size = x * x + y * y
	if size < 1.0e-280 {
		return { off, size, z: Complex.from_reals(floatexp(re), floatexp(im)) }
	}
	z = Complex.from_f64(x - (x * off.re - y * off.im), y - (x * off.im + y * off.re))
	at = z.to_f64()
	(dx, dy) = (at.re - x, at.im - y)
	{ off: { re: off.re + (dx * x + dy * y) / size, im: off.im + (dy * x - dx * y) / size }, size, z }
}

floatexp : BigFloat -> FloatExp
floatexp = |x| FloatExp.from_parts(x.to_f32_parts())

word : List(U8), U32 -> List(U8)
word = |out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

word_at : List(U8), U64 -> U32
word_at = |bytes, at| {
	byte = |k| (bytes.get(at + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
	byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3))
}

test_view : F64, F64, U32 -> Orbit.View
test_view = |re, im, limit| {
	center_re: BigFloat.from_f64(re, 2) ?? BigFloat.zero(2),
	center_im: BigFloat.from_f64(im, 2) ?? BigFloat.zero(2),
	limit,
	scale: FloatExp.from_f64(0.001),
}

# The orbit of -1 is 0, -1, 0, -1; that of 1 escapes after 0, 1, 2, 5.
expect Orbit.points(test_view(-1, 0, 3)).map(|z| z.to_f64().re) == [0, -1, 0, -1]

expect Orbit.points(test_view(1, 0, 100)).map(|z| z.to_f64().re) == [0, 1, 2, 5]

# `|Z| = 2` stays, and a point outside by less than an F64 shows is outside, on both sides of the choice of the step.
expect {
	view = test_view(-2, 0, 5)
	tiny = BigFloat.from_u64(1, 2).times_pow2(-90)
	out = { ..view, center_re: view.center_re.minus(tiny) }
	Orbit.points(view).map(|z| z.to_f64().re) == [0, -2, 2, 2, 2, 2] and Orbit.points(out).len() == 2 and Orbit.points({ ..out, center_im: tiny }).len() == 2
}

# Where nothing is rounded, the two steps are the same: (3 - 2i)^2 + 1 + 5i = 6 - 7i.
expect {
	at = |re, im| { im: BigFloat.from_i64(im, 2), re: BigFloat.from_i64(re, 2) }
	apart(at(3, -2), at(1, 5)) == at(6, -7) and BigFloat.complex_square_plus(at(3, -2), at(1, 5)) == at(6, -7)
}

# The step for a center on the real axis, and for one beside it. Two limbs hold 128 bits, and a step nearly doubles a
# difference, so after 400 steps two orbits that round in another way have nothing in common.
expect {
	view = test_view(-1.8765432123456789, 0, 400)
	c = { im: view.center_im, re: view.center_re }
	points = Orbit.points(view)
	points == walk(view, |z| apart(z, c)) and points != walk(view, |z| BigFloat.complex_square_plus(z, c))
}

expect {
	view = { ..test_view(-1.8765432123456789, 0, 400), center_im: BigFloat.from_u64(1, 2).times_pow2(-400) }
	c = { im: view.center_im, re: view.center_re }
	points = Orbit.points(view)
	points == walk(view, |z| BigFloat.complex_square_plus(z, c)) and points != walk(view, |z| apart(z, c))
}

expect Orbit.points(test_view(3, 0, 100)).len() == 2 and Orbit.points(test_view(0, 0, 0)).len() == 2

expect Orbit.reference(test_view(-1, 0, 1)) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 191]

# The product of the points, which every `dz` has, is that of the exact orbit up to a few roundings
# after any number of iterations: here the orbit is close to a cycle for 12000 of them. Points
# that are each the nearest have a product that is 4000 roundings off (3e-4).
expect {
	at = |x| BigFloat.from_str(x, 7) ?? BigFloat.zero(7)
	(re, im) = (
		at("-0.77661059259970185656403950255299474932817032143986600096924365785204686090459870878696142803205041429132937443851811918717"),
		at("0.134608961675028166056737270233057809541187496220403617339979232755439969261824346863746737537208675713465421561764115586677"),
	)
	points = Orbit.points({ center_im: im, center_re: re, limit: 12000, scale: FloatExp.zero })
	var $x = BigFloat.zero(7)
	var $y = BigFloat.zero(7)
	var $off = { re: 0.0.F64, im: 0.0.F64 }
	var $worst = 0.0.F64
	for point in points.drop_first(1) {
		cross = $x.times($y)
		$x = $x.square().minus($y.square()).plus(re)
		$y = cross.plus(cross).plus(im)
		(x, y, z) = ($x.to_f64(), $y.to_f64(), point.to_f64())
		size = x * x + y * y
		(dx, dy) = (z.re - x, z.im - y)
		$off = { re: $off.re + (dx * x + dy * y) / size, im: $off.im + (dy * x - dx * y) / size }
		$worst = $worst.max($off.re.abs()).max($off.im.abs())
	}
	points.len() == 12001 and $worst < 3.0e-7
}

# 0 and -1 as `im`, `re`; a point of `2^-200` is 0.
expect Orbit.plain(Orbit.reference(test_view(-1, 0, 1))) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 191]

expect Orbit.plain(Orbit.bytes([Complex.from_parts({ re: 1, im: 0, e: -200 })])) == List.repeat(0, 8)
