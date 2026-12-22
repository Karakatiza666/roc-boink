import bigfloat.BigFloat
import floatexp.FloatExp
import floatexp.Complex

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
		prec = view.center_re.prec.max(view.center_im.prec)
		four = BigFloat.from_parts(Bool.False, [4], 0, Bool.False, prec)
		var $zr = BigFloat.zero(prec)
		var $zi = BigFloat.zero(prec)
		var $out = [Complex.zero]
		var $n = 0.U32
		while $n < view.limit.max(1) {
			re2 = $zr.square()
			im2 = $zi.square()
			cross = $zr.mul($zi)
			$zi = cross.add(cross).add(view.center_im)
			$zr = re2.sub(im2).add(view.center_re)
			$out = $out.append(Complex.from_reals(floatexp($zr), floatexp($zi)))
			if $zr.square().add($zi.square()).compare(four) == Greater {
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

	## `bytes(points(view))`.
	reference : Orbit.View -> List(U8)
	reference = |view| Orbit.bytes(Orbit.points(view))
}

floatexp : BigFloat -> FloatExp
floatexp = |x| FloatExp.from_parts(x.to_floatexp())

word : List(U8), U32 -> List(U8)
word = |out, w| out.append(w.to_u8_wrap()).append(w.shr_zf_wrap(8).to_u8_wrap()).append(w.shr_zf_wrap(16).to_u8_wrap()).append(w.shr_zf_wrap(24).to_u8_wrap())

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
