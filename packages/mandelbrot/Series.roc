import bigfloat.BigFloat
import floatexp.FloatExp
import floatexp.Complex
import Cpu
import Math
import Orbit

## The series approximation of the first iterations: on the reference orbit
## `dz_n = a dc + b dc^2 + c dc^3 + ...` with the same `a`, `b`, `c` for every pixel, so all of
## them start `Math.shallow` at iteration `n` with this sum in place of `n` turns each. The longer
## the start, the smaller the `|dc|` for which the sum holds: `entries` has one entry for every
## 32 iterations with its radius, and `start` takes the longest one that covers a picture. So
## a zoom or a pan takes another entry of the same list.
Series :: [].{

	## The sum after `n` iterations; it holds for `|dc| <= radius`.
	Entry : { a : Complex, b : Complex, c : Complex, n : U32, radius : FloatExp }

	## What the kernel starts with (`Math.PerturbParams`): the coefficients for
	## `u = (dc / 2^step_e) * shrink`, which is at most 1, so that none leaves F32. `skip` 0: no start.
	Start : { s1i : F32, s1r : F32, s2i : F32, s2r : F32, s3i : F32, s3r : F32, shrink : F32, skip : U32 }

	none : Series.Start
	none = { s1i: 0, s1r: 0, s2i: 0, s2r: 0, s3i: 0, s3r: 0, shrink: 0, skip: 0 }

	## The iterations between two entries.
	every : U64
	every = 32

	## The part of `dz` that the sum may drop: `2^-24`, as `Bla.epsilon`.
	epsilon : F64
	epsilon = 5.9604644775390625e-8

	## The entries of an orbit, until one holds for less than `2^-66`: `Math.shallow` draws no
	## pixel below `2^-60`, so no coefficient leaves the range of F64. The first term that is
	## dropped, `d dc^4`, gives the radius: `|d| r^3 <= epsilon |a|` in every iteration so far.
	## And in the last one `|dz|` is at most half of `|Z|`, so no pixel is due for a rebase there.
	entries : List(Complex) -> List(Series.Entry)
	entries = |orbit| Series.entries_of(orbit, Series.epsilon)

	entries_of : List(Complex), F64 -> List(Series.Entry)
	entries_of = |orbit, part| {
		zero = { re: 0.0.F64, im: 0.0.F64 }
		var $a = zero
		var $b = zero
		var $c = zero
		var $d = zero
		# The cube of the radius.
		var $cube = 1.0.F64
		var $out = []
		var $n = 0.U64
		# The point after the last entry must exist: the kernel reads it.
		while $n + 2 < orbit.len() {
			z = (orbit.get($n) ?? Complex.zero).to_f64()
			twice = { re: z.re * 2, im: z.im * 2 }
			ab = times($a, $b)
			ac = times($a, $c)
			d = plus(times(twice, $d), plus({ re: ac.re * 2, im: ac.im * 2 }, times($b, $b)))
			c = plus(times(twice, $c), { re: ab.re * 2, im: ab.im * 2 })
			b = plus(times(twice, $b), times($a, $a))
			a = plus(times(twice, $a), { re: 1, im: 0 })
			$a = a
			$b = b
			$c = c
			$d = d
			$n = $n + 1
			dropped = size(d)
			if dropped > 0 {
				$cube = $cube.min(part * size(a) / dropped)
			}
			if !($cube > 2.5e-60) {
				break
			}
			if $n.rem_by(Series.every) == 0 {
				next = (orbit.get($n) ?? Complex.zero).to_f64()
				near = if (size(a) > 0) size(next) / (2 * size(a)) else 0
				radius = $cube.pow(0.3333333333333333).min(near)
				$out = $out.append({ a: complex(a), b: complex(b), c: complex(c), n: $n.to_u32_wrap(), radius: FloatExp.from_f64(radius) })
			}
		}
		$out
	}

	## The entries as bytes, for the answer of a job: 12 words each, `a`, `b` and `c` as in
	## `Orbit.bytes`, `n`, and the radius (`e`, `m`).
	bytes : List(Series.Entry) -> List(U8)
	bytes = |list| {
		words = |z| [z.e.to_u32_wrap(), z.im.to_bits(), z.re.to_bits()]
		Cpu.word_bytes(list.fold([], |out, x| out.concat(words(x.a)).concat(words(x.b)).concat(words(x.c)).concat([x.n, x.radius.e.to_u32_wrap(), x.radius.m.to_bits()])))
	}

	## The start of a picture with pixels of `step` whose largest `|dc|` is `reach`
	## (`Camera.reach`): the longest entry of `list` (`bytes`) that covers it and is not past
	## `limit`. Of the same orbit, so its points are there.
	start : List(U8), { limit : U32, reach : FloatExp, step : FloatExp } -> Series.Start
	start = |list, { limit, reach, step }| {
		var $at = list.len() // stride
		while $at > 0 {
			$at = $at - 1
			w = Cpu.words_of(list.sublist({ start: $at * stride + 36, len: 12 }))
			n = w.get(0) ?? 0
			radius : FloatExp
			radius = { e: (w.get(1) ?? 0).to_i32_wrap(), m: F32.from_bits(w.get(2) ?? 0) }
			if n <= limit and FloatExp.order_relative_to(reach, radius) != After {
				c = Cpu.words_of(list.sublist({ start: $at * stride, len: 36 }))
				# `|dc| < 2^top`; the term of `dc^k` takes `2^(k top)`.
				top = reach.e + 1
				part = |word, power| Math.plain(F32.from_bits(c.get(word) ?? 0), (c.get(word // 3 * 3) ?? 0).to_i32_wrap() + power * top)
				return {
					s1i: part(1, 1),
					s1r: part(2, 1),
					s2i: part(4, 2),
					s2r: part(5, 2),
					s3i: part(7, 3),
					s3r: part(8, 3),
					shrink: Math.plain(1, step.e - top),
					skip: n,
				}
			}
		}
		Series.none
	}
}

# The bytes of an entry.
stride : U64
stride = 48

Pair : { re : F64, im : F64 }

times : Pair, Pair -> Pair
times = |x, y| { re: x.re * y.re - x.im * y.im, im: x.re * y.im + x.im * y.re }

plus : Pair, Pair -> Pair
plus = |x, y| { re: x.re + y.re, im: x.im + y.im }

size : Pair -> F64
size = |x| (x.re * x.re + x.im * x.im).sqrt()

complex : Pair -> Complex
complex = |x| Complex.from_f64(x.re, x.im)

# A spiral, about 940 iterations a pixel at a pixel of `2^-46`.
test_orbit : List(Complex)
test_orbit = {
	at = |x| BigFloat.from_str(x, 3) ?? BigFloat.zero(3)
	Orbit.points({ center_im: at("0.134608961675028166056737270233057809541187496220404"), center_re: at("-0.776610592599701856564039502552994749328170321439866"), limit: 1400, scale: FloatExp.zero })
}

# How far a pixel `(x, y)` away (in pixels of `2^e`) is, after the start of the kernel, from the
# iterations it stands for, in F64: the part of `dz`. And the iterations. `reach` in pixels.
test_start : List(U8), I32, F64, { x : F64, y : F64 } -> { off : F64, skip : U32 }
test_start = |list, e, reach, at| {
	step : FloatExp
	step = { m: 1, e }
	first = Series.start(list, { limit: 2200, reach: step.times(FloatExp.from_f64(reach)), step })
	params = { ..Cpu.perturb_view, chunk: 0, height: 1, limit: 2200, off_x: at.x.to_f32_wrap(), off_y: at.y.to_f32_wrap(), orbit_len: test_orbit.len().to_u32_wrap(), s1i: first.s1i, s1r: first.s1r, s2i: first.s2i, s2r: first.s2r, s3i: first.s3i, s3r: first.s3r, shrink: first.shrink, skip: first.skip, step_e: e, step_m: 1, width: 1 }
	# With `chunk` 0 the kernel does no turn, so the state is that of the start.
	got = Math.shallow(
		0,
		{
			params: Cpu.Buf.from_list([params]),
			plain: Cpu.Buf.from_list(Cpu.plain_points(Orbit.plain(Orbit.bytes(test_orbit)))),
			state: Cpu.Buf.from_list([{ done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }]),
		},
	)
	pixel = step.to_f64()
	dc = { re: at.x * pixel, im: at.y * pixel }
	want = test_orbit.take_first(first.skip.to_u64()).fold(
		{ re: 0.0.F64, im: 0.0.F64 },
		|dz, point| {
			z = point.to_f64()
			plus(times(plus({ re: z.re * 2, im: z.im * 2 }, dz), dz), dc)
		},
	)
	apart = size({ re: got.dzr.to_f64() - want.re, im: got.dzi.to_f64() - want.im })
	{ off: if (got.n == first.skip and got.k == first.skip and got.done == 0 and size(want) > 0) apart / size(want) else 1, skip: first.skip }
}

# At a pixel of `2^-46` the pixels at the edge of a 1920 by 1080 view start past a third of their
# iterations, and `dz` is right to the digits of F32. So for a deeper view, with a longer
# start, and at the edge of the widest view that takes an entry.
expect {
	list = Series.bytes(Series.entries(test_orbit))
	right = |e, reach, x, y, least| {
		s = test_start(list, e, reach, { x, y })
		s.off < 4.0e-7 and s.skip >= least
	}
	right(-46, 1103, 960, -540, 320) and right(-46, 1103, -960, 540, 320) and right(-46, 1103, 3, 1, 320) and right(-52, 1103, 960, 540, 600) and right(-36, 1103, -960, -540, 128) and right(-46, 9000, 8000, 4000, 320)
}

expect {
	entries = Series.entries(test_orbit)
	list = Series.bytes(entries)
	# Each entry, at its own radius.
	entries.len() > 10 and entries.all(
		|x| {
			reach = x.radius.to_f64() * 0.999
			e = -60
			pixel : FloatExp
			pixel = { m: 1, e }
			pixels = reach / pixel.to_f64()
			s = test_start(list, e, pixels, { x: pixels * 0.8, y: pixels * 0.6 })
			s.skip >= x.n and s.off < 4.0e-7
		},
	)
}

# No start for a view that no entry covers, nor past the limit; a lower limit takes an earlier entry.
expect {
	list = Series.bytes(Series.entries(test_orbit))
	at = |e, limit| Series.start(list, { limit, reach: { m: 1, e: e + 10 }, step: { m: 1, e } }).skip
	at(-20, 2200) == 0 and at(-52, 100) == 96 and at(-52, 31) == 0 and at(-52, 2200) > at(-46, 2200) and Series.start([], { limit: 9, reach: FloatExp.zero, step: { m: 1, e: -50 } }) == Series.none
}

# An orbit that ends (outside `|Z| <= 2`, or at its limit) has no entry past its last point but one.
expect Series.entries(test_orbit.take_first(66)).map(|x| x.n) == [32, 64] and Series.entries(test_orbit.take_first(65)).map(|x| x.n) == [32] and Series.entries([]) == []

# At the radius of an entry `|dz|` is at most half of `|Z|`, also where the orbit comes near zero:
# here its point 32 is `2^-30`.
expect {
	small = Complex.from_f64(9.313225746154785e-10, 0)
	orbit = test_orbit.take_first(100).map_with_index(|z, i| if (i == 32) small else z)
	match Series.entries(orbit) {
		[first, ..] => first.n == 32 and first.radius.to_f64() * size(first.a.to_f64()) < 4.7e-10
		_ => Bool.False
	}
}
