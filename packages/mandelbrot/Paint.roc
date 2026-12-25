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

	## What the look of a pixel knows of its neighbours: the change of the smooth count over one
	## pixel of the surface, right (`cx`) and down (`cy`), and `steep`, the length of the larger
	## change to a side on each axis. All 0 for a pixel on its own.
	Around : { cx : F32, cy : F32, steep : F32 }

	## The colour of a field word on its own, the plain picture: a cycle of 64 iterations. The
	## phase is taken in the word, which an `F32` cannot hold in full.
	shade : U32 -> { a : F32, b : F32, g : F32, r : F32 }
	shade = |word| {
		c = Paint.palette(Paint.phase(word), 1, 1, 1)
		{ a: 1, b: Paint.encode(Paint.shoulder(c.b)), g: Paint.encode(Paint.shoulder(c.g)), r: Paint.encode(Paint.shoulder(c.r)) }
	}

	## The colour of the full look: the palette, damped where its bands are narrower than a few
	## pixels; a relief light from the gradient of the count; a glow where the set is within a
	## part of a pixel; a dither of less than one 8-bit step, by the pixel `index` of the surface.
	lit : U32, U32, Paint.Around -> { a : F32, b : F32, g : F32, r : F32 }
	lit = |word, index, around| Paint.screen(Paint.light(word, around), index)

	## The linear light of the full look, before the dither: what samples of a pixel add up in
	## (`Samples`).
	light : U32, Paint.Around -> { b : F32, g : F32, r : F32 }
	light = |word, around| {
		# Cycles of the palette over one pixel.
		q = around.steep * (1.0 / 64.0)
		a1 = 1 - 0.7 * Paint.ramp(q, 0.0833, 0.3333)
		a2 = 1 - Paint.ramp(q, 0.0417, 0.1667)
		a3 = 1 - Paint.ramp(q, 0.0278, 0.1111)
		base = Paint.palette(Paint.phase(word), a1, a2, a3)

		# The slope of the surface, at most 1 (45 degrees), and less where it would alias.
		keep = 1 - Paint.ramp(q, 0.0625, 0.5)
		length = (around.cx * around.cx + around.cy * around.cy).sqrt()
		tilt = keep * 0.6 / (1 + 0.6 * length)
		nx = 0 - around.cx * tilt
		ny = 0 - around.cy * tilt
		unit = 1 / (nx * nx + ny * ny + 1).sqrt()
		# A light from the upper left. A flat part keeps its colour.
		diffuse = (nx * -0.4804 + ny * -0.6005 + 0.6394) * unit
		lamp = 1 + 0.8 * (diffuse - 0.6394)
		half = ((nx * -0.2653 + ny * -0.3316 + 0.9053) * unit).max(0)
		h2 = half * half
		h4 = h2 * h2
		h8 = h4 * h4
		h16 = h8 * h8
		shine = 0.18 * (h16 * h16 - 0.0416).max(0)

		# The distance to the set in pixels, from the gradient: `1 / (ln 2 * steep)`.
		distance = 1.442695 / around.steep.max(0.001)
		near = Paint.ramp(0.6 - distance, 0, 0.6)
		glow = 0.22 * near * (1 - Paint.ramp(q, 0.125, 0.75))

		{
			b: Paint.shoulder(base.b * lamp + shine + glow),
			g: Paint.shoulder(base.g * lamp + shine + glow * 0.75),
			r: Paint.shoulder(base.r * lamp + shine + glow * 0.45),
		}
	}

	## Linear light as the sRGB colour of the surface pixel `index`, with its dither.
	screen : { b : F32, g : F32, r : F32 }, U32 -> { a : F32, b : F32, g : F32, r : F32 }
	screen = |c, index| {
		h = Paint.hash(index)
		dither = (h.shr_zf_wrap(24).to_f32() - 127.5) * (1.0 / 256.0) * (1.0 / 255.0)
		{ a: 1, b: Paint.encode(c.b) + dither, g: Paint.encode(c.g) + dither, r: Paint.encode(c.r) + dither }
	}

	## The place of a word in the cycle of the palette, in radians.
	phase : U32 -> F32
	phase = |word| word.bitwise_and(0x003F_FFFF).to_f32() * (6.2831855 / 4194304.0)

	## The palette at `turn`, in linear light. It is a smooth cycle in Oklab (indigo, blue, a
	## pale ice, amber, rust, plum) as three harmonics, each scaled by its part `a1` to `a3`:
	## with all of them 0 it is the mean colour of the cycle.
	palette : F32, F32, F32, F32 -> { b : F32, g : F32, r : F32 }
	palette = |turn, a1, a2, a3| {
		c1 = turn.cos()
		s1 = turn.sin()
		c2 = c1 * c1 - s1 * s1
		s2 = 2 * c1 * s1
		c3 = c2 * c1 - s2 * s1
		s3 = s2 * c1 + c2 * s1
		l = 0.5464 + a1 * (-0.3264 * c1 + 0.1571 * s1) + a2 * (-0.0018 * c2 - 0.0271 * s2) + a3 * (0.0132 * c3 + 0.0069 * s3)
		a = 0.0206 + a1 * (-0.0108 * c1 - 0.0689 * s1) + a2 * (-0.0148 * c2 + 0.0051 * s2) + a3 * (0.0045 * c3 + 0.0057 * s3)
		b = -0.0072 + a1 * (-0.1077 * c1 - 0.0674 * s1) + a2 * (0.0226 * c2 + 0.0066 * s2) + a3 * (0.004 * c3 - 0.002 * s3)
		Paint.linear(l, a, b)
	}

	## Oklab to linear sRGB (Ottosson), with no channel below 0.
	linear : F32, F32, F32 -> { b : F32, g : F32, r : F32 }
	linear = |l, a, b| {
		x = l + 0.39633778 * a + 0.21580376 * b
		y = l - 0.105561346 * a - 0.06385417 * b
		z = l - 0.08948418 * a - 1.2914855 * b
		x3 = x * x * x
		y3 = y * y * y
		z3 = z * z * z
		{
			b: (-0.0041960863 * x3 - 0.7034186 * y3 + 1.7076147 * z3).max(0),
			g: (-1.268438 * x3 + 2.6097574 * y3 - 0.34131938 * z3).max(0),
			r: (4.0767417 * x3 - 3.3077116 * y3 + 0.23096993 * z3).max(0),
		}
	}

	## Light above 0.75 is bent so that it never reaches 1.
	shoulder : F32 -> F32
	shoulder = |x| if (x <= 0.75) x else 1 - 0.0625 / (x - 0.5)

	## The sRGB value of linear light in [0, 1], within 0.3 of an 8-bit step: three square roots.
	encode : F32 -> F32
	encode = |x| {
		s1 = x.sqrt()
		s2 = s1.sqrt()
		s3 = s2.sqrt()
		0.662002687 * s1 + 0.684122060 * s2 - 0.323583601 * s3 - 0.0225411470 * x
	}

	## 0 up to `low`, 1 from `high`, and a smooth step between.
	ramp : F32, F32, F32 -> F32
	ramp = |x, low, high| {
		t = ((x - low) / (high - low)).max(0).min(1)
		t * t * (3 - 2 * t)
	}

	## A mix of the bits of a pixel index.
	hash : U32 -> U32
	hash = |index| {
		a = index.plus_wrap(1).times_wrap(0x9E37_79B1)
		b = a.bitwise_xor(a.shr_zf_wrap(15)).times_wrap(0x85EB_CA6B)
		b.bitwise_xor(b.shr_zf_wrap(13))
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

# A colour of the full look, without its dither, as 8-bit steps.
steps : U32, Paint.Around -> { b : F32, g : F32, r : F32 }
steps = |count, around| {
	c = Paint.lit(count * 65536, 0, around)
	h = Paint.hash(0).shr_zf_wrap(24).to_f32()
	dither = (h - 127.5) * (1.0 / 256.0)
	{ b: c.b * 255 - dither, g: c.g * 255 - dither, r: c.r * 255 - dither }
}

flat : Paint.Around
flat = { cx: 0, cy: 0, steep: 0 }

spread : { b : F32, g : F32, r : F32 }, { b : F32, g : F32, r : F32 } -> F32
spread = |x, y| (x.r - y.r).abs().max((x.g - y.g).abs()).max((x.b - y.b).abs())

# With no slope the full look is the plain one, but for the dither.
expect [0.U32, 7, 16, 23, 40, 55].all(
	|n| {
		plain = Paint.shade(n * 65536)
		spread(steps(n, flat), { b: plain.b * 255, g: plain.g * 255, r: plain.r * 255 }) < 0.01
	},
)

# The light and the dark of the cycle, 8 and 40 iterations, are far apart. Where a band is
# narrow (32 iterations a pixel) they are less than half as far, but not one grey.
expect {
	contrast = |steep| {
		around = { cx: 0, cy: 0, steep }
		spread(steps(8, around), steps(40, around))
	}
	contrast(0) > 120 and contrast(32) < contrast(0) * 0.5 and contrast(32) > 30 and contrast(5) > contrast(32)
}

# The light is from the upper left: a slope up to the right, or downwards, faces it.
expect {
	at = |cx, cy| {
		c = steps(24, { cx, cy, steep: 0 })
		c.r + c.g + c.b
	}
	at(1, 0) > at(0, 0) + 10 and at(-1, 0) < at(0, 0) - 10 and at(0, 1) > at(0, 0) + 10 and at(0, -1) < at(0, 0) - 10
}

# Near the set, within half a pixel of it, a pixel glows.
expect {
	blue = |steep| steps(56, { cx: 0, cy: 0, steep }).b
	blue(6) > blue(1) + 15
}

# The dither is less than one 8-bit step, and not the same everywhere.
expect {
	at = |index| Paint.lit(24 * 65536, index, flat).g * 255
	values = [0.U32, 1, 2, 3, 4, 5, 6, 7].map(at)
	values.all(|v| (v - at(0)).abs() < 1) and values.any(|v| (v - at(0)).abs() > 0.2)
}

# The sRGB curve within half a step.
expect [(0.0.F32, 0.0.F32), (0.002, 6.6), (0.05, 63.2), (0.214, 127.5), (0.5, 187.5), (1.0, 255.0)].all(|(x, want)| (Paint.encode(x) * 255 - want).abs() < 0.8)

# The shoulder leaves the low light, joins it without a step and never reaches 1.
expect Paint.shoulder(0.5) == 0.5 and (Paint.shoulder(0.7501) - 0.7501).abs() < 0.0001 and Paint.shoulder(100) < 1 and Paint.shoulder(1) > 0.85
