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
	points : Orbit.View -> List(Complex)
	points = |view| {
		prec = view.center_re.precision().max(view.center_im.precision())
		four = BigFloat.from_u64(4, prec)
		var $zr = BigFloat.zero(prec)
		var $zi = BigFloat.zero(prec)
		# The squares of both, for the test of this point and for the next one.
		var $re2 = BigFloat.zero(prec)
		var $im2 = BigFloat.zero(prec)
		var $out = [Complex.zero]
		var $n = 0.U32
		while $n < view.limit.max(1) {
			cross = $zr.times($zi)
			$zi = cross.plus(cross).plus(view.center_im)
			$zr = $re2.minus($im2).plus(view.center_re)
			$out = $out.append(Complex.from_reals(floatexp($zr), floatexp($zi)))
			$re2 = $zr.square()
			$im2 = $zi.square()
			if $re2.plus($im2).order_relative_to(four) == After {
				break
			}
			$n = $n + 1
		}
		$out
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

expect Orbit.points(test_view(3, 0, 100)).len() == 2 and Orbit.points(test_view(0, 0, 0)).len() == 2

expect Orbit.reference(test_view(-1, 0, 1)) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 191]

# 0 and -1 as `im`, `re`; a point of `2^-200` is 0.
expect Orbit.plain(Orbit.reference(test_view(-1, 0, 1))) == [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 128, 191]

expect Orbit.plain(Orbit.bytes([Complex.from_parts({ re: 1, im: 0, e: -200 })])) == List.repeat(0, 8)
