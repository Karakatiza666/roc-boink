## The number `m * 2^e`. A normalized value has `|m|` in `[1, 2)`, or is zero as
## `{ m: 0, e: 0 }`; every function here gives a normalized value and takes normalized ones
## (`from_parts` and `normalize` make one). Results round as `F32` does (nearest, ties to
## even). An infinity or a NaN keeps `e` at 0. The exponent must stay in `I32` range.
FloatExp := { m : F32, e : I32 }.{

	is_eq : _

	zero : FloatExp
	zero = { m: 0, e: 0 }

	from_parts : { m : F32, e : I32 } -> FloatExp
	from_parts = |parts| FloatExp.normalize({ m: parts.m, e: parts.e })

	normalize : FloatExp -> FloatExp
	normalize = |x| {
		bits = x.m.to_bits()
		field = bits.shr_zf_wrap(23).bitwise_and(0xFF)
		if field == 0xFF {
			{ m: x.m, e: 0 }
		} else if field == 0 {
			if x.m == 0 {
				FloatExp.zero
			} else {
				# A subnormal mantissa: scale it up by 2^24 first.
				FloatExp.normalize({ m: x.m * 16777216, e: x.e - 24 })
			}
		} else {
			m = F32.from_bits(bits.bitwise_and(0x807F_FFFF).bitwise_or(0x3F80_0000))
			{ m, e: x.e + field.to_i32_wrap() - 127 }
		}
	}

	from_f32 : F32 -> FloatExp
	from_f32 = |f| FloatExp.normalize({ m: f, e: 0 })

	## Rounded to the 24 bits of an `F32`, with the exponent of the `F64`.
	from_f64 : F64 -> FloatExp
	from_f64 = |f| {
		bits = f.to_bits()
		field = bits.shr_zf_wrap(52).bitwise_and(0x7FF)
		if field == 0x7FF {
			{ m: f.to_f32_wrap(), e: 0 }
		} else if field == 0 {
			if bits.bitwise_and(0x7FFF_FFFF_FFFF_FFFF) == 0 {
				FloatExp.zero
			} else {
				scaled = FloatExp.from_f64(f * 18014398509481984.0)
				{ m: scaled.m, e: scaled.e - 54 }
			}
		} else {
			one = bits.bitwise_and(0x800F_FFFF_FFFF_FFFF).bitwise_or(0x3FF0_0000_0000_0000)
			# The mantissa can round up to 2.
			FloatExp.normalize({ m: F64.from_bits(one).to_f32_wrap(), e: field.to_i32_wrap() - 1023 })
		}
	}

	## The nearest `F64`; infinity above its range, and subnormal or zero below it.
	to_f64 : FloatExp -> F64
	to_f64 = |x| {
		m = x.m.to_f64()
		if x.e > 1023 {
			m * F64.infinity
		} else if x.e >= -1022 {
			m * pow2_f64(x.e)
		} else if x.e < -1076 {
			m * 0.0
		} else {
			m * pow2_f64(-1022) * pow2_f64(x.e + 1022)
		}
	}

	## `2^n` for `n` in `[-1022, 1023]`.
	pow2_f64 : I32 -> F64
	pow2_f64 = |n| F64.from_bits((n + 1023).to_u64_wrap().shl_wrap(52))

	## `2^n` for `n` in `[-126, 127]`.
	pow2 : I32 -> F32
	pow2 = |n| F32.from_bits((n + 127).to_u32_wrap().shl_wrap(23))

	is_zero : FloatExp -> Bool
	is_zero = |x| x.m == 0

	negate : FloatExp -> FloatExp
	negate = |x| if (x.m == 0) x else { m: F32.negate(x.m), e: x.e }

	abs : FloatExp -> FloatExp
	abs = |x| { m: x.m.abs(), e: x.e }

	## `x * 2^k`, with no rounding.
	mul_pow2 : FloatExp, I32 -> FloatExp
	mul_pow2 = |x, k| if (x.m == 0) x else { m: x.m, e: x.e + k }

	add : FloatExp, FloatExp -> FloatExp
	add = |a, b|
		if a.m == 0 {
			b
		} else if b.m == 0 {
			a
		} else if a.e >= b.e {
			FloatExp.add_ordered(a, b)
		} else {
			FloatExp.add_ordered(b, a)
		}

	## `add` of nonzero values with `a.e >= b.e`.
	add_ordered : FloatExp, FloatExp -> FloatExp
	add_ordered = |a, b| {
		gap = a.e - b.e
		if gap > 25 {
			# b is below a quarter of the last bit of a.
			a
		} else {
			FloatExp.normalize({ m: a.m + b.m * pow2(0 - gap), e: a.e })
		}
	}

	sub : FloatExp, FloatExp -> FloatExp
	sub = |a, b| a.add(b.negate())

	mul : FloatExp, FloatExp -> FloatExp
	mul = |a, b| FloatExp.normalize({ m: a.m * b.m, e: a.e + b.e })

	square : FloatExp -> FloatExp
	square = |x| x.mul(x)

	compare : FloatExp, FloatExp -> [Less, Equal, Greater]
	compare = |a, b| {
		sa = sign(a)
		sb = sign(b)
		if sa != sb {
			if (sa < sb) Less else Greater
		} else if sa == 0 {
			Equal
		} else if a.e != b.e {
			if ((a.e < b.e) == (sa > 0)) Less else Greater
		} else if a.m < b.m {
			Less
		} else if a.m > b.m {
			Greater
		} else {
			Equal
		}
	}

	sign : FloatExp -> I8
	sign = |x| if (x.m > 0) 1 else if (x.m < 0) -1 else 0
}

same : FloatExp, F64 -> Bool
same = |x, f| x == FloatExp.from_f64(f)

next_seed : U64 -> U64
next_seed = |s| s.times_wrap(6364136223846793005).plus_wrap(1442695040888963407)

# An F32 with a random sign and mantissa and an exponent in [-8, 8].
random_f32 : U64 -> F32
random_f32 = |s| {
	field = 119 + s.shr_zf_wrap(40).rem_by(17)
	mant = s.shr_zf_wrap(13).bitwise_and(0x7F_FFFF)
	sign = s.bitwise_and(0x8000_0000_0000_0000).shr_zf_wrap(32)
	F32.from_bits(sign.bitwise_or(field.shl_wrap(23)).bitwise_or(mant).to_u32_wrap())
}

# add, sub, mul and compare agree with F32 (computed as F64, which holds the exact result).
agrees_with_f64 : U64, U64 -> Bool
agrees_with_f64 = |seed, count| {
	var $s = seed
	var $ok = Bool.True
	for _ in 0.U64..<count {
		$s = next_seed($s)
		a = random_f32($s).to_f64()
		$s = next_seed($s)
		b = random_f32($s).to_f64()
		x = FloatExp.from_f64(a)
		y = FloatExp.from_f64(b)
		order = if (a < b) Less else if (a > b) Greater else Equal
		$ok = $ok and same(x.add(y), a + b) and same(x.sub(y), a - b) and same(x.mul(y), a * b) and x.compare(y) == order and x.compare(x) == Equal
	}
	$ok
}

expect agrees_with_f64(7, 500)

expect FloatExp.from_f64(12.0) == { m: 1.5, e: 3 } and FloatExp.from_f64(-0.375) == { m: -1.5, e: -2 } and FloatExp.from_f32(1.0) == { m: 1, e: 0 }

expect FloatExp.from_parts({ m: 12, e: -5 }) == { m: 1.5, e: -2 } and FloatExp.from_parts({ m: 0, e: 77 }) == FloatExp.zero and FloatExp.from_f64(-0.0) == FloatExp.zero

# A subnormal F32 mantissa normalizes: 2^-149.
expect FloatExp.from_parts({ m: F32.from_bits(1), e: 0 }) == { m: 1, e: -149 }

# The smallest subnormal F64, and a mantissa that rounds up to 2.
expect FloatExp.from_f64(F64.from_bits(1)) == { m: 1, e: -1074 } and FloatExp.from_f64(1.9999999999) == { m: 1, e: 1 }

expect [0.0, 1.0, -1.5, 1.0715086071862673e301, -9.332636185032189e-302, 4.9e-324].all(|f| FloatExp.from_f64(f).to_f64() == f)

expect FloatExp.from_parts({ m: 1, e: 2000 }).to_f64() == F64.infinity and FloatExp.from_parts({ m: -1, e: -2000 }).to_f64() == 0.0

# Beyond the exponent range of F64.
huge : FloatExp
huge = FloatExp.from_parts({ m: 1.5, e: 100_000 })

expect huge.square() == { m: 1.125, e: 200_001 } and huge.mul(huge.mul_pow2(-200_000)) == { m: 1.125, e: 1 }

expect huge.add(huge) == { m: 1.5, e: 100_001 } and huge.sub(huge) == FloatExp.zero and huge.add(huge.negate()) == FloatExp.zero

expect huge.add(FloatExp.from_f32(1.0)) == huge and FloatExp.from_f32(1.0).add(huge) == huge

# 1 - 2^-25 (a tie) stays 1.0, and 1 - 1.5 * 2^-25 gives the value below 1.
unit : FloatExp
unit = FloatExp.from_f32(1.0)

expect unit.sub(unit.mul_pow2(-25)) == unit and unit.sub(FloatExp.from_parts({ m: 1.5, e: -25 })) == FloatExp.from_f32(F32.from_bits(0x3F7F_FFFF)) and unit.sub(unit.mul_pow2(-24)) != unit

expect unit.negate().compare(unit) == Less and unit.compare(unit.negate()) == Greater and FloatExp.zero.compare(unit.negate()) == Greater and FloatExp.zero.compare(unit) == Less

expect huge.negate().compare(unit.negate()) == Less and huge.compare(unit) == Greater and huge.mul_pow2(-200_000).compare(unit) == Less and FloatExp.zero.compare(FloatExp.zero) == Equal

expect FloatExp.zero.mul(huge) == FloatExp.zero and FloatExp.zero.negate() == FloatExp.zero and unit.negate().mul(unit.negate()) == unit
