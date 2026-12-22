import Limbs

## A binary floating point number with a set precision. The value is
## `(-1)^neg * (limbs / 2^(64 * prec)) * 2^exp`, so a nonzero `|x|` is in `[2^(exp-1), 2^exp)`.
## A nonzero value has `prec` limbs with the top bit set; zero has no limbs.
## Every result is rounded to nearest, ties to even. The result of an operation on two values
## has the larger precision. There is no infinity and no NaN. The exponent is an `I64`.
##
## `prec` is in limbs of 64 bits; `BigFloat.limbs_for_digits(100)` gives the limbs for 100
## decimal digits (with a guard limb).
BigFloat := { neg : Bool, exp : I64, limbs : List(U64), prec : U64 }.{

	## Limbs that hold `digits` decimal digits, plus one guard limb.
	limbs_for_digits : U64 -> U64
	limbs_for_digits = |digits| (digits * 3322).div_trunc_by(64000) + 2

	zero : U64 -> BigFloat
	zero = |prec| { neg: Bool.False, exp: 0, limbs: [], prec: prec.max(1) }

	## The value `(-1)^neg * n * 2^bin_exp` rounded to `prec` limbs. `n` is a little-endian
	## integer. `lost` says that a fraction below the lowest bit of `n` was dropped before.
	from_parts : Bool, List(U64), I64, Bool, U64 -> BigFloat
	from_parts = |neg, n, bin_exp, lost, prec| {
		p = prec.max(1)
		len = Limbs.bit_len(n)
		target = 64 * p
		if len == 0 {
			BigFloat.zero(p)
		} else if len <= target {
			{ neg, exp: bin_exp + len.to_i64_wrap(), limbs: Limbs.shl(n, target - len).take_first(p), prec: p }
		} else {
			drop = len - target
			kept = Limbs.shr(n, drop).take_first(p)
			half = Limbs.bit(n, drop - 1)
			odd = Limbs.at(kept, 0).bitwise_and(1) == 1
			up = half and (odd or lost or Limbs.any_below(n, drop - 1))
			rounded = if (up) Limbs.add(kept, [1]) else kept
			# A carry out of the top gives exactly 2^target.
			over = rounded.len() > p
			limbs = if (over) Limbs.shr(rounded, 1).take_first(p) else rounded
			carried = if (over) len + 1 else len
			{ neg, exp: bin_exp + carried.to_i64_wrap(), limbs, prec: p }
		}
	}

	## The binary exponent of the lowest limb bit.
	lsb_exp : BigFloat -> I64
	lsb_exp = |x| x.exp - (64 * x.prec).to_i64_wrap()

	with_prec : BigFloat, U64 -> BigFloat
	with_prec = |x, prec| if (x.is_zero()) BigFloat.zero(prec) else BigFloat.from_parts(x.neg, x.limbs, x.lsb_exp(), Bool.False, prec)

	is_zero : BigFloat -> Bool
	is_zero = |x| x.limbs.is_empty()

	is_negative : BigFloat -> Bool
	is_negative = |x| x.neg

	negate : BigFloat -> BigFloat
	negate = |x| if (x.is_zero()) x else { ..x, neg: !x.neg }

	abs : BigFloat -> BigFloat
	abs = |x| { ..x, neg: Bool.False }

	## `x * 2^k`, with no rounding.
	mul_pow2 : BigFloat, I64 -> BigFloat
	mul_pow2 = |x, k| if (x.is_zero()) x else { ..x, exp: x.exp + k }

	add : BigFloat, BigFloat -> BigFloat
	add = |a, b| {
		p = a.prec.max(b.prec)
		if a.is_zero() {
			b.with_prec(p)
		} else if b.is_zero() {
			a.with_prec(p)
		} else {
			x = a.with_prec(p)
			y = b.with_prec(p)
			if (x.exp >= y.exp) BigFloat.add_ordered(x, y) else BigFloat.add_ordered(y, x)
		}
	}

	## `add` of nonzero values of one precision with `a.exp >= b.exp`.
	add_ordered : BigFloat, BigFloat -> BigFloat
	add_ordered = |a, b| {
		gap = (a.exp - b.exp).to_u64_wrap()
		if gap > 64 * a.prec + 2 {
			# b is below a quarter of the last bit of a.
			a
		} else {
			big = Limbs.shl(a.limbs, gap)
			small = b.limbs
			base = b.lsb_exp()
			if a.neg == b.neg {
				BigFloat.from_parts(a.neg, Limbs.add(big, small), base, Bool.False, a.prec)
			} else {
				match Limbs.order(big, small) {
					Before => BigFloat.from_parts(b.neg, Limbs.sub(Limbs.trim(small), Limbs.trim(big)), base, Bool.False, a.prec)
					_ => BigFloat.from_parts(a.neg, Limbs.sub(big, small), base, Bool.False, a.prec)
				}
			}
		}
	}

	sub : BigFloat, BigFloat -> BigFloat
	sub = |a, b| a.add(b.negate())

	mul : BigFloat, BigFloat -> BigFloat
	mul = |a, b| {
		p = a.prec.max(b.prec)
		if a.is_zero() or b.is_zero() {
			BigFloat.zero(p)
		} else {
			BigFloat.from_parts(a.neg != b.neg, Limbs.mul(a.limbs, b.limbs), a.lsb_exp() + b.lsb_exp(), Bool.False, p)
		}
	}

	square : BigFloat -> BigFloat
	square = |x| x.mul(x)

	compare : BigFloat, BigFloat -> [Less, Equal, Greater]
	compare = |a, b|
		if a.is_zero() and b.is_zero() {
			Equal
		} else if a.is_zero() {
			if (b.neg) Greater else Less
		} else if b.is_zero() {
			if (a.neg) Less else Greater
		} else if a.neg != b.neg {
			if (a.neg) Less else Greater
		} else if a.neg {
			BigFloat.compare_magnitude(b, a)
		} else {
			BigFloat.compare_magnitude(a, b)
		}

	## Compare `|a|` and `|b|` of nonzero values.
	compare_magnitude : BigFloat, BigFloat -> [Less, Equal, Greater]
	compare_magnitude = |a, b|
		if a.exp != b.exp {
			if (a.exp < b.exp) Less else Greater
		} else {
			p = a.prec.max(b.prec)
			x = a.with_prec(p)
			y = b.with_prec(p)
			match Limbs.order(x.limbs, y.limbs) {
				Before => Less
				Same => Equal
				After => Greater
			}
		}

	## Equality of values, whatever the precision.
	is_eq : BigFloat, BigFloat -> Bool
	is_eq = |a, b| a.compare(b) == Equal

	## The exact value of `f` (when `prec >= 1`, every finite `F64` fits).
	from_f64 : F64, U64 -> Try(BigFloat, [NotFinite])
	from_f64 = |f, prec| {
		bits = f.to_bits()
		neg = bits.shr_zf_wrap(63) == 1
		field = bits.shr_zf_wrap(52).bitwise_and(0x7FF)
		frac = bits.bitwise_and(0x000F_FFFF_FFFF_FFFF)
		if field == 0x7FF {
			Err(NotFinite)
		} else if field == 0 {
			Ok(BigFloat.from_parts(neg, [frac], -1074, Bool.False, prec))
		} else {
			Ok(BigFloat.from_parts(neg, [frac.bitwise_or(0x0010_0000_0000_0000)], field.to_i64_wrap() - 1075, Bool.False, prec))
		}
	}

	## The top `keep` bits (`keep <= 63`) of a nonzero `x`, rounded to nearest, ties to even.
	## The result can be `2^keep`.
	round_top : BigFloat, U64 -> U64
	round_top = |x, keep| {
		top = Limbs.at(x.limbs, x.prec - 1)
		below = 64 - keep
		mant = if (keep == 0) 0 else top.shr_zf_wrap(below.to_u8_wrap())
		half = top.shr_zf_wrap((below - 1).to_u8_wrap()).bitwise_and(1) == 1
		rest = (below > 1 and top.shl_wrap((keep + 1).to_u8_wrap()) != 0) or Limbs.any_below(x.limbs, 64 * (x.prec - 1))
		if (half and (rest or mant.bitwise_and(1) == 1)) mant + 1 else mant
	}

	## The nearest `F64`; infinity above its range, and subnormal or zero below it.
	to_f64 : BigFloat -> F64
	to_f64 = |x|
		if x.is_zero() {
			F64.from_bits(0)
		} else {
			sign = if (x.neg) 0x8000_0000_0000_0000.U64 else 0
			e = x.exp - 1
			bits =
				if e > 1023 {
					0x7FF0_0000_0000_0000
				} else if e >= -1022 {
					# The leading bit of the mantissa adds one to the exponent field.
					(e + 1022).to_u64_wrap().shl_wrap(52) + x.round_top(53)
				} else if e < -1075 {
					0
				} else {
					x.round_top((53 + 1022 + e).to_u64_wrap())
				}
			F64.from_bits(sign.bitwise_or(bits))
		}

	## The nearest `m * 2^e` with `m` an `F32` in `[1, 2)` (the form of the `floatexp`
	## package: `FloatExp.from_parts(x.to_floatexp())`). The exponent is held in `I32` range.
	to_floatexp : BigFloat -> { m : F32, e : I32 }
	to_floatexp = |x|
		if x.is_zero() {
			{ m: 0, e: 0 }
		} else {
			top = x.round_top(24)
			carry = top == 0x100_0000
			mant = if (carry) 0x80_0000 else top
			e = if (carry) x.exp else x.exp - 1
			sign = if (x.neg) 0x8000_0000.U32 else 0
			bits = mant.bitwise_and(0x7F_FFFF).to_u32_wrap().bitwise_or(0x3F80_0000).bitwise_or(sign)
			{ m: F32.from_bits(bits), e: e.max(-2147483648).min(2147483647).to_i32_wrap() }
		}

	## Read `[+-]digits[.digits][(e|E)[+-]digits]`, rounded to `prec` limbs. A decimal
	## exponent beyond a million is `ExponentRange`.
	from_str : Str, U64 -> Try(BigFloat, [BadNumber, ExponentRange])
	from_str = |text, prec| {
		bytes = text.to_utf8()
		len = bytes.len()
		var $i = 0.U64
		var $neg = Bool.False
		if byte_at(bytes, 0) == '-' or byte_at(bytes, 0) == '+' {
			$neg = byte_at(bytes, 0) == '-'
			$i = 1
		}
		var $n = []
		var $chunk = 0.U64
		var $held = 0.U64
		var $digits = 0.U64
		var $frac = 0.I64
		var $dot = Bool.False
		var $more = Bool.True
		while $more and $i < len {
			c = byte_at(bytes, $i)
			if c >= '0' and c <= '9' {
				$chunk = $chunk * 10 + (c - '0').to_u64()
				$held = $held + 1
				$digits = $digits + 1
				if $dot {
					$frac = $frac + 1
				}
				if $held == 19 {
					$n = Limbs.mul_add_small($n, Limbs.pow10(19), $chunk)
					$chunk = 0
					$held = 0
				}
				$i = $i + 1
			} else if c == '.' and !$dot {
				$dot = Bool.True
				$i = $i + 1
			} else {
				$more = Bool.False
			}
		}
		$n = Limbs.mul_add_small($n, Limbs.pow10($held), $chunk)
		var $exp = 0.I64
		var $bad = $digits == 0
		if $i < len and (byte_at(bytes, $i) == 'e' or byte_at(bytes, $i) == 'E') {
			$i = $i + 1
			var $minus = Bool.False
			if byte_at(bytes, $i) == '-' or byte_at(bytes, $i) == '+' {
				$minus = byte_at(bytes, $i) == '-'
				$i = $i + 1
			}
			var $count = 0.U64
			while $i < len and byte_at(bytes, $i) >= '0' and byte_at(bytes, $i) <= '9' {
				# Large enough to fail the range test below, small enough never to overflow.
				$exp = ($exp * 10 + (byte_at(bytes, $i) - '0').to_i64()).min(100_000_000)
				$count = $count + 1
				$i = $i + 1
			}
			$bad = $bad or $count == 0
			if $minus {
				$exp = 0 - $exp
			}
		}
		if $bad or $i != len {
			Err(BadNumber)
		} else {
			scale = $exp - $frac
			if scale > 1_000_000 or scale < -1_000_000 {
				Err(ExponentRange)
			} else {
				Ok(BigFloat.from_decimal($neg, Limbs.trim($n), scale, prec))
			}
		}
	}

	byte_at : List(U8), U64 -> U8
	byte_at = |bytes, i| List.get(bytes, i) ?? 0

	## `(-1)^neg * n * 10^scale`, rounded once.
	from_decimal : Bool, List(U64), I64, U64 -> BigFloat
	from_decimal = |neg, n, scale, prec|
		if scale >= 0 {
			BigFloat.from_parts(neg, Limbs.mul_pow10(n, scale.to_u64_wrap()), 0, Bool.False, prec)
		} else {
			k = (0 - scale).to_u64_wrap()
			# Enough bits of the quotient for the precision and the rounding bit.
			divisor_bits = (k * 3322).div_trunc_by(1000) + 2
			want = 64 * prec.max(1) + 2 + divisor_bits
			have = Limbs.bit_len(n)
			shift = if (want > have) want - have else 0
			d = Limbs.div_pow10(Limbs.shl(n, shift), k)
			BigFloat.from_parts(neg, d.q, 0 - shift.to_i64_wrap(), d.lost, prec)
		}

	## `|x| * 10^s * 2` rounded down, and whether anything was lost (nonzero `x`).
	scaled : BigFloat, I64 -> { q : List(U64), lost : Bool }
	scaled = |x, s| {
		e = x.lsb_exp() + 1
		up = if (e > 0) e.to_u64_wrap() else 0
		down = if (e < 0) (0 - e).to_u64_wrap() else 0
		raised = Limbs.shl(x.limbs, up)
		if s >= 0 {
			n = Limbs.mul_pow10(raised, s.to_u64_wrap())
			{ q: Limbs.trim(Limbs.shr(n, down)), lost: Limbs.any_below(n, down) }
		} else {
			d = Limbs.div_pow10(raised, (0 - s).to_u64_wrap())
			{ q: Limbs.trim(Limbs.shr(d.q, down)), lost: d.lost or Limbs.any_below(d.q, down) }
		}
	}

	## `digits` significant decimal digits, rounded to nearest, ties to even, as
	## `-d.ddde-12`; zero is `0`. The cost grows with the size of the exponent.
	to_str : BigFloat, U64 -> Str
	to_str = |x, digits| {
		if x.is_zero() {
			"0"
		} else {
			want = digits.max(1)
			# floor(log10(|x|)), at most one too low or too high.
			guess = (x.exp - 1).to_f64() * 0.30102999566398119521
			var $e = guess.floor_to_i64_try() ?? 0
			var $text = ""
			while $text.count_utf8_bytes() != want {
				r = x.scaled(want.to_i64_wrap() - 1 - $e)
				half = Limbs.at(r.q, 0).bitwise_and(1) == 1
				whole = Limbs.trim(Limbs.shr(r.q, 1))
				up = half and (r.lost or Limbs.at(whole, 0).bitwise_and(1) == 1)
				$text = Limbs.to_dec_str(if (up) Limbs.add(whole, [1]) else whole)
				if $text.count_utf8_bytes() > want {
					$e = $e + 1
				} else if $text.count_utf8_bytes() < want {
					$e = $e - 1
				}
			}
			bytes = $text.to_utf8()
			head = Str.from_utf8_lossy(bytes.take_first(1))
			tail = Str.from_utf8_lossy(bytes.drop_first(1))
			sign = if (x.neg) "-" else ""
			point = if (tail.is_empty()) "" else "."
			"${sign}${head}${point}${tail}e${$e.to_str()}"
		}
	}
}

# Test helpers.

of : Str, U64 -> BigFloat
of = |text, prec| BigFloat.from_str(text, prec) ?? BigFloat.zero(prec)

num : F64, U64 -> BigFloat
num = |x, prec| BigFloat.from_f64(x, prec) ?? BigFloat.zero(prec)

next_seed : U64 -> U64
next_seed = |s| s.times_wrap(6364136223846793005).plus_wrap(1442695040888963407)

# A finite F64 with a random sign and mantissa and an exponent near 1.
random_f64 : U64 -> F64
random_f64 = |s| {
	mixed = s.shr_zf_wrap(11).bitwise_xor(s.shl_wrap(31))
	field = 1003 + s.shr_zf_wrap(40).rem_by(41)
	sign = s.bitwise_and(0x8000_0000_0000_0000)
	F64.from_bits(sign.bitwise_or(field.shl_wrap(52)).bitwise_or(mixed.bitwise_and(0x000F_FFFF_FFFF_FFFF)))
}

same_bits : F64, F64 -> Bool
same_bits = |a, b| a.to_bits() == b.to_bits()

# add, sub, mul and compare agree with F64 on random pairs (two limbs hold the exact result).
agrees_with_f64 : U64, U64 -> Bool
agrees_with_f64 = |seed, count| {
	var $s = seed
	var $ok = Bool.True
	for _ in 0.U64..<count {
		$s = next_seed($s)
		a = random_f64($s)
		$s = next_seed($s)
		b = random_f64($s)
		x = num(a, 2)
		y = num(b, 2)
		order = if (a < b) Less else if (a > b) Greater else Equal
		$ok = $ok and same_bits(x.add(y).to_f64(), a + b) and same_bits(x.sub(y).to_f64(), a - b) and same_bits(x.mul(y).to_f64(), a * b) and x.compare(y) == order and y.compare(x) == (if (order == Less) Greater else if (order == Greater) Less else Equal)
	}
	$ok
}

expect agrees_with_f64(1, 300)

# Equal and opposite values give zero, and zero has no sign.
expect num(1.5, 2).sub(num(1.5, 2)).is_zero() and !num(-1.5, 2).add(num(1.5, 2)).is_negative()

expect num(0.0, 2).negate() == num(0.0, 2) and !num(0.0, 2).negate().is_negative() and num(-0.0, 2).to_str(5) == "0"

expect BigFloat.zero(2).mul(num(-3.0, 2)).is_zero() and BigFloat.zero(2).add(num(-3.0, 2)) == num(-3.0, 2)

expect num(-2.0, 2).mul(num(-3.0, 2)) == num(6.0, 2) and num(-2.0, 2).mul(num(3.0, 2)) == num(-6.0, 2) and num(-2.0, 2).square() == num(4.0, 2)

expect num(-3.0, 2).compare(num(-2.0, 2)) == Less and num(-2.0, 2).compare(num(-3.0, 2)) == Greater and num(-1.0, 2).compare(BigFloat.zero(2)) == Less and BigFloat.zero(2).compare(num(-1.0, 2)) == Greater

# Equality is of values, not of precision.
expect num(0.1, 1) == num(0.1, 7)

# F64 round trips, subnormals and the range ends included.
expect [0.0, 1.0, -1.0, 0.1, -1234567.875, 1.7976931348623157e308, -2.2250738585072014e-308, 4.9e-324, 1.5e-320].all(|x| same_bits(num(x, 1).to_f64(), x))

expect num(1.0, 1).to_floatexp() == { m: 1, e: 0 } and num(-12.0, 1).to_floatexp() == { m: -1.5, e: 3 } and BigFloat.zero(1).to_floatexp() == { m: 0, e: 0 }

# 1 - 2^-30 rounds up to 1.0 at 24 bits.
expect num(1.0, 2).sub(num(1.0, 2).mul_pow2(-30)).to_floatexp() == { m: 1, e: 0 }

expect of("1e-5000", 3).to_floatexp().e == -16610 and of("1e-5000", 3).to_f64() == 0.0

# Rounding of to_f64 at the low end: half the smallest subnormal goes to even (zero).
low_end : F64 -> F64
low_end = |scale| num(scale, 2).mul_pow2(-1074).to_f64()

expect low_end(0.5) == 0.0 and same_bits(low_end(0.75), F64.from_bits(1)) and same_bits(low_end(1.5), F64.from_bits(2)) and low_end(0.25) == 0.0

expect num(1.0, 1).mul_pow2(1024).to_f64() == F64.infinity and num(-1.0, 1).mul_pow2(5000).to_f64() == F64.negate(F64.infinity)

# to_f64 rounds ties to even: 1 + 2^-53 goes down, 1 + 3 * 2^-53 goes up.
expect same_bits(num(1.0, 2).add(num(1.0, 2).mul_pow2(-53)).to_f64(), 1.0)

expect same_bits(num(1.0, 2).add(num(3.0, 2).mul_pow2(-53)).to_f64(), F64.from_bits(0x3FF0_0000_0000_0002))

# A sticky bit far below the tie rounds up.
expect same_bits(num(1.0, 3).add(num(1.0, 3).mul_pow2(-53)).add(num(1.0, 3).mul_pow2(-150)).to_f64(), F64.from_bits(0x3FF0_0000_0000_0001))

expect BigFloat.from_f64(F64.infinity, 2) == Err(NotFinite)

# Carry and borrow chains across every limb.
expect of("6277101735386680763835789423207666416102355444464034512895", 4).add(num(1.0, 4)).to_str(58) == "6.277101735386680763835789423207666416102355444464034512896e57"

expect of("6277101735386680763835789423207666416102355444464034512896", 4).sub(num(1.0, 4)).to_str(58) == "6.277101735386680763835789423207666416102355444464034512895e57"

expect of("340282366920938463463374607431768211455", 5).square().to_str(78) == "1.15792089237316195423570985008687907852589419931798687112530834793049593217025e77"

# Addition of values far apart keeps the larger one.
expect num(1.0, 2).add(num(1.0, 2).mul_pow2(-1000)) == num(1.0, 2) and num(1.0, 2).sub(num(1.0, 2).mul_pow2(-1000)) == num(1.0, 2)

# 1 - 2^-128 is exact at two limbs, and not at one.
expect num(1.0, 2).sub(num(1.0, 2).mul_pow2(-128)) != num(1.0, 2) and num(1.0, 1).sub(num(1.0, 1).mul_pow2(-128)) == num(1.0, 1)

# Exact product of two long decimal strings.
expect of("314159265358979323846264338327950288419716939937510582097494459", 7).mul(of("271828182845904523536028747135266249775724709369995957496696762", 7)).to_str(125) == "8.5397342226735670654635508695465744950348885357651149618796010996400308128465617086587964465544038881186949128462929098241758e124"

# Beyond the exponent range of F64.
expect of("1e-5000", 4).square().to_str(10) == "1.000000000e-10000" and of("-2.5e6000", 4).mul(of("4e6000", 4)).to_str(5) == "-1.0000e12001"

expect of("1", 3).to_str(1) == "1e0" and of("-0.5", 3).to_str(3) == "-5.00e-1" and of("12345e-3", 3).to_str(5) == "1.2345e1"

# to_str rounds ties to even, and a carry adds a digit.
expect of("2.5", 3).to_str(1) == "2e0" and of("3.5", 3).to_str(1) == "4e0" and of("9.9996", 3).to_str(4) == "1.000e1" and of("0.99999", 3).to_str(2) == "1.0e0"

expect of("+1.5E+2", 2) == num(150.0, 2) and of(".5", 2) == num(0.5, 2) and of("5.", 2) == num(5.0, 2) and of("-000", 2).is_zero()

expect ["", "-", ".", "e5", "1e", "1e+", "1.2.3", "1x", " 1"].all(|t| BigFloat.from_str(t, 2) == Err(BadNumber))

expect BigFloat.from_str("1e2000000", 2) == Err(ExponentRange) and BigFloat.from_str("1e-99999999999999999999", 2) == Err(ExponentRange)

expect of("0.1", 1).to_f64() == 0.1

expect of("0.333333333333333333333333333333333333333333333333", 2).to_f64() == 1.0 / 3.0

# 1 + 2^-64 is a tie at one limb; a digit far below it rounds up, so the remainder counts.
tie : Str
tie = "1.0000000000000000000542101086242752217003726400434970855712890625"

expect of(tie, 1) == num(1.0, 1) and of("${tie}${"0".repeat(100)}1", 1) == num(1.0, 2).add(num(1.0, 2).mul_pow2(-63))

# Newton's iteration for 1/sqrt(z).
inv_sqrt : BigFloat -> BigFloat
inv_sqrt = |z| {
	half_three = num(1.5, z.prec)
	half_z = z.mul_pow2(-1)
	var $y = num(1.0 / F64.sqrt(z.to_f64()), z.prec)
	for _ in 0.U64..<5 {
		$y = $y.mul(half_three.sub(half_z.mul($y.square())))
	}
	$y
}

sqrt : BigFloat -> BigFloat
sqrt = |z| z.mul(inv_sqrt(z))

reciprocal : BigFloat -> BigFloat
reciprocal = |x| {
	two = num(2.0, x.prec)
	var $y = num(1.0 / x.to_f64(), x.prec)
	for _ in 0.U64..<5 {
		$y = $y.mul(two.sub(x.mul($y)))
	}
	$y
}

# The Gauss-Legendre iteration for pi.
pi : U64 -> BigFloat
pi = |prec| {
	var $a = num(1.0, prec)
	var $b = inv_sqrt(num(2.0, prec))
	var $t = num(0.25, prec)
	var $p = num(1.0, prec)
	for _ in 0.U64..<8 {
		next = $a.add($b).mul_pow2(-1)
		$b = sqrt($a.mul($b))
		$t = $t.sub($p.mul($a.sub(next).square()))
		$a = next
		$p = $p.mul_pow2(1)
	}
	$a.add($b).square().mul(reciprocal($t.mul_pow2(2)))
}

expect sqrt(num(2.0, BigFloat.limbs_for_digits(150))).to_str(150) == "1.41421356237309504880168872420969807856967187537694807317667973799073247846210703885038753432764157273501384623091229702492483605585073721264412149710e0"

expect pi(BigFloat.limbs_for_digits(150)).to_str(150) == "3.14159265358979323846264338327950288419716939937510582097494459230781640628620899862803482534211706798214808651328230664709384460955058223172535940813e0"
