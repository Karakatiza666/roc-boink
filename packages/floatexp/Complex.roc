import FloatExp

## The complex number `(re + i * im) * 2^e`: two `F32` parts with one `I32` exponent, the
## layout of the orbit and pixel buffers of a perturbation kernel. A normalized value has the
## larger part in `[1, 2)` by magnitude, or is zero as `{ re: 0, im: 0, e: 0 }`. Every
## function gives a normalized value and takes normalized ones. A part far smaller than the
## other keeps only what an `F32` can hold at that exponent.
Complex := { re : F32, im : F32, e : I32 }.{

	is_eq : _

	zero : Complex
	zero = { re: 0, im: 0, e: 0 }

	from_parts : { re : F32, im : F32, e : I32 } -> Complex
	from_parts = |parts| Complex.normalize({ re: parts.re, im: parts.im, e: parts.e })

	normalize : Complex -> Complex
	normalize = |z| {
		ar = z.re.abs()
		ai = z.im.abs()
		top = if (ar > ai) ar else ai
		if top == 0 {
			Complex.zero
		} else {
			# The exponent of the larger part; the zero mantissa of FloatExp is not possible here.
			k = FloatExp.from_f32(top).e
			# In two steps, as 2^-k need not be an F32.
			half = (0 - k).div_trunc_by(2)
			a = FloatExp.pow2(half)
			b = FloatExp.pow2(0 - k - half)
			{ re: z.re * a * b, im: z.im * a * b, e: z.e + k }
		}
	}

	from_f64 : F64, F64 -> Complex
	from_f64 = |re, im| Complex.from_reals(FloatExp.from_f64(re), FloatExp.from_f64(im))

	from_reals : FloatExp, FloatExp -> Complex
	from_reals = |re, im|
		if re.is_zero() and im.is_zero() {
			Complex.zero
		} else {
			e = if (re.is_zero()) im.e else if (im.is_zero()) re.e else re.e.max(im.e)
			Complex.normalize({ re: part(re, e), im: part(im, e), e })
		}

	## The mantissa of `x` at the exponent `e >= x.e`.
	part : FloatExp, I32 -> F32
	part = |x, e| if (x.is_zero() or e - x.e > 149) 0 else x.m * FloatExp.pow2((x.e - e).max(-126)) * FloatExp.pow2((x.e - e + 126).min(0))

	real : Complex -> FloatExp
	real = |z| FloatExp.from_parts({ m: z.re, e: z.e })

	imag : Complex -> FloatExp
	imag = |z| FloatExp.from_parts({ m: z.im, e: z.e })

	to_f64 : Complex -> { re : F64, im : F64 }
	to_f64 = |z| { re: z.real().to_f64(), im: z.imag().to_f64() }

	is_zero : Complex -> Bool
	is_zero = |z| z.re == 0 and z.im == 0

	negate : Complex -> Complex
	negate = |z| { re: F32.negate(z.re), im: F32.negate(z.im), e: z.e }

	## `2 * z`, with no rounding.
	double : Complex -> Complex
	double = |z| if (z.is_zero()) z else { re: z.re, im: z.im, e: z.e + 1 }

	add : Complex, Complex -> Complex
	add = |a, b|
		if a.is_zero() {
			b
		} else if b.is_zero() {
			a
		} else if a.e >= b.e {
			Complex.add_ordered(a, b)
		} else {
			Complex.add_ordered(b, a)
		}

	## `add` of nonzero values with `a.e >= b.e`.
	add_ordered : Complex, Complex -> Complex
	add_ordered = |a, b| {
		gap = a.e - b.e
		if gap > 126 {
			a
		} else {
			s = FloatExp.pow2(0 - gap)
			Complex.normalize({ re: a.re + b.re * s, im: a.im + b.im * s, e: a.e })
		}
	}

	sub : Complex, Complex -> Complex
	sub = |a, b| a.add(b.negate())

	mul : Complex, Complex -> Complex
	mul = |a, b| Complex.normalize({ re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re, e: a.e + b.e })

	square : Complex -> Complex
	square = |z| Complex.normalize({ re: (z.re - z.im) * (z.re + z.im), im: 2 * z.re * z.im, e: z.e + z.e })

	## `|z|^2`.
	norm_sq : Complex -> FloatExp
	norm_sq = |z| FloatExp.from_parts({ m: z.re * z.re + z.im * z.im, e: z.e + z.e })

	## `|a| < |b|`: the test of Zhuoran rebasing is `abs_lt(z_ref.add(dz), dz)`.
	abs_lt : Complex, Complex -> Bool
	abs_lt = |a, b| a.norm_sq().compare(b.norm_sq()) == Less
}

c : F64, F64 -> Complex
c = |re, im| Complex.from_f64(re, im)

expect c(3, -12) == { re: 0.375, im: -1.5, e: 3 } and c(0, 0) == Complex.zero and c(0, 5) == { re: 0, im: 1.25, e: 2 }

expect Complex.from_parts({ re: 6, im: 1, e: 10 }) == { re: 1.5, im: 0.25, e: 12 } and Complex.from_parts({ re: 0, im: 0, e: 9 }) == Complex.zero

expect c(1, 2).add(c(3, -5)) == c(4, -3) and c(1, 2).sub(c(1, 2)) == Complex.zero and c(1, 2).mul(c(3, -5)) == c(13, 1) and c(3, 2).square() == c(5, 12) and c(1, -2).double() == c(2, -4)

expect c(1.0e-300, 2.0e-300).mul(c(1.0e-300, 0)).norm_sq().e < -3900

expect c(1, 1).add(c(1.0e-60, 1.0e-60)) == c(1, 1) and c(1.0e-60, 0).add(c(1, 1)) == c(1, 1) and Complex.zero.add(c(1.0e-60, 0)) == c(1.0e-60, 0)

expect c(0.1, 0).abs_lt(c(0, 0.2)) and !c(0, 0.2).abs_lt(c(0.1, 0)) and !c(1, 0).abs_lt(c(0, 1)) and c(-1, 0).add(c(0.9, 0)).abs_lt(c(0.9, 0))

# The perturbation step dz' = 2 Z dz + dz^2 + dc, with rebasing, against the same in F64.
perturbation : F64, F64, F64, U64 -> { ok : Bool, rebases : U64 }
perturbation = |cr, ci, dc, steps| {
	var $zr = 0.0.F64
	var $zi = 0.0.F64
	var $orbit = []
	for _ in 0.U64..<(steps + 1) {
		$orbit = $orbit.append({ re: $zr, im: $zi })
		nr = $zr * $zr - $zi * $zi + cr
		$zi = 2.0 * $zr * $zi + ci
		$zr = nr
	}
	delta = c(dc, dc)
	var $dz = Complex.zero
	var $er = 0.0.F64
	var $ei = 0.0.F64
	var $k = 0.U64
	var $ok = Bool.True
	var $rebases = 0.U64
	for _ in 0.U64..<steps {
		z = List.get($orbit, $k) ?? { re: 0.0, im: 0.0 }
		ref = c(z.re, z.im)
		$dz = ref.double().add($dz).mul($dz).add(delta)
		nr = 2.0 * (z.re * $er - z.im * $ei) + ($er * $er - $ei * $ei) + dc
		$ei = 2.0 * (z.re * $ei + z.im * $er) + 2.0 * $er * $ei + dc
		$er = nr
		$k = $k + 1
		next = List.get($orbit, $k) ?? { re: 0.0, im: 0.0 }
		full = c(next.re, next.im).add($dz)
		if full.abs_lt($dz) {
			$dz = full
			$er = next.re + $er
			$ei = next.im + $ei
			$k = 0
			$rebases = $rebases + 1
		}
		got = $dz.to_f64()
		scale = $er.abs() + $ei.abs()
		$ok = $ok and (got.re - $er).abs() <= 0.001 * scale and (got.im - $ei).abs() <= 0.001 * scale
	}
	{ ok: $ok, rebases: $rebases }
}

expect perturbation(-0.75, 0.005, 1.0e-60, 100).ok

expect perturbation(-0.1, 0.5, 1.0e-9, 100).ok

# This orbit passes near zero, so the loop rebases.
rebased = perturbation(-0.12, 0.74, 0.01, 100)

expect rebased.ok and rebased.rebases > 10
