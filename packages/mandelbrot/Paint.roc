## The smooth count of a pixel that left the disk, and the colour that it has. `Math` calls
## these functions, so each is part of the kernels too.
Paint :: [].{

	## `log2` of a positive normal `x`, within 2e-5 (the 12-16 `F32` has none): the exponent bits,
	## and a polynomial for `log2(1 + t)` of the mantissa `1 + t`. The polynomial is exact at
	## `t = 0` and `t = 1`, so there is no step at a power of two.
	log2 : F32 -> F32
	log2 = |x| {
		bits = x.to_bits()
		exponent = bits.shr_zf_wrap(23).to_i32_wrap().minus_wrap(127)
		t = F32.from_bits(bits.bitwise_and(0x007F_FFFF).bitwise_or(0x3F80_0000)) - 1
		p = ((t * -0.045149025 + 0.14842661) * t - 0.2671794) * t + 0.44191703
		exponent.to_f32() + (t + t * (1 - t) * p)
	}

	## The field word of a pixel that left the disk `|z|^2 <= 256` after `n` iterations with
	## `|z|^2 = size`: the smooth count `n + 4 - log2(log2 size)` in 1/65536. It is continuous
	## across the bands of `n`, and does not depend on the limit. The 4 keeps it above 0 (0 is
	## the word of a pixel with nothing to show).
	field : U32, F32 -> U32
	field = |n, size| {
		fraction = (Paint.log2(Paint.log2(size)) * 65536 + 0.5).to_u32_wrap()
		n.plus_wrap(4).times_wrap(65536).minus_wrap(fraction)
	}

	## The colour of a field word: a cycle of 64 iterations. The phase is taken in the word,
	## which an `F32` cannot hold in full.
	shade : U32 -> { a : F32, b : F32, g : F32, r : F32 }
	shade = |word| {
		turn = word.bitwise_and(0x003F_FFFF).to_f32() * (6.2831855 / 4194304.0)
		{
			a: 1,
			b: 0.5 - 0.5 * (turn + 1.75).cos(),
			g: 0.5 - 0.5 * (turn + 0.75).cos(),
			r: 0.5 - 0.5 * turn.cos(),
		}
	}
}

# The powers of two are exact, and other values are near.
expect [1.0, 2.0, 8.0, 1024.0, 0.25].map(|x| Paint.log2(x)) == [0.0, 1.0, 3.0, 10.0, -2.0]

expect [(3.0.F32, 1.5849625.F32), (1.4142135, 0.5), (10.0, 3.321928), (256.5, 8.002815), (65000.0, 15.988153)].all(|(x, want)| (Paint.log2(x) - want).abs() < 0.0001)

# `log2 x^2` is twice `log2 x`, over the mantissas and across a power of two.
expect {
	var $worst = 0.0.F32
	for i in 0.U32..<1000 {
		x = 1.0.F32 + i.to_f32() * 0.003
		$worst = $worst.max((Paint.log2(x * x) - 2 * Paint.log2(x)).abs())
	}
	$worst < 0.0001
}

# `|z|^2 = 256` is `log2 log2 = 3`, `65536` is 4.
expect Paint.field(1, 256) == 131072 and Paint.field(7, 65536) == 7 * 65536 and Paint.field(20000, 256) == 20001 * 65536

# The palette repeats every 64 iterations, and differs within them.
expect Paint.shade(123456) == Paint.shade(123456 + 64 * 65536) and Paint.shade(123456) != Paint.shade(123456 + 32 * 65536)

# The colour follows the fraction of the count, not only its whole part.
expect Paint.shade(10 * 65536) != Paint.shade(10 * 65536 + 32768)
