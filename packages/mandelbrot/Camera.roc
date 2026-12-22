import bigfloat.BigFloat
import floatexp.FloatExp
import Bla
import Orbit

## The view of an explorer app: pan and zoom, the method and the iteration limit for a depth,
## and the reuse of a reference orbit. Pure, so every platform (and `roc test`) shares it.
Camera :: [].{

	## The center, in the precision of the depth, and the height of the picture in the plane.
	## The width follows from the shape of the surface.
	View : { im : BigFloat, re : BigFloat, span : FloatExp }

	## The reference orbit of one view (`orbit`, and its `table`, empty for none), with what
	## `fits` needs: the center it was made at, its iteration limit and the radius of the
	## largest `dc` of the table.
	Reference : { im : BigFloat, limit : U32, orbit : List(U8), radius : FloatExp, re : BigFloat, table : List(U8) }

	## The input of the orbit job: builtins only, so a message codec takes it.
	Request : { im : Camera.Parts, limit : U32, radius_e : I32, radius_m : U32, re : Camera.Parts, table : Bool }

	## The fields of a `BigFloat`.
	Parts : { exp : I64, limbs : List(U64), neg : Bool, prec : U64 }

	## The answer of the orbit job: the orbit bytes (`Orbit.bytes`) and the table bytes.
	Answer : { orbit : List(U8), table : List(U8) }

	## The whole set, 3 units high.
	home : Camera.View
	home = { im: Camera.number(0.0, 2), re: Camera.number(-0.5, 2), span: FloatExp.from_f64(3.0) }

	## `x` in `prec` limbs; zero for a value that is not finite.
	number : F64, U64 -> BigFloat
	number = |x, prec| BigFloat.from_f64(x, prec) ?? BigFloat.zero(prec)

	## The limbs that a center needs at `span`: 40 bits below a pixel of a 4K surface.
	precision : FloatExp -> U64
	precision = |span| (0 - span.e).max(0).to_u64_wrap().plus_wrap(40).div_trunc_by(64) + 2

	## `x * factor`, with the factor kept in range: a span between 8 and `2^-4000`.
	scaled : FloatExp, F64 -> FloatExp
	scaled = |span, factor| {
		next = span.mul(FloatExp.from_f64(factor))
		if next.e >= 3 {
			FloatExp.from_f64(8.0)
		} else if next.e < -4000 {
			span
		} else {
			next
		}
	}

	## Zoom by `factor` (below 1 is in). The point `anchor`, in heights right of and above the
	## middle of the picture, stays where it is.
	zoom : Camera.View, F64, { x : F64, y : F64 } -> Camera.View
	zoom = |view, factor, anchor| {
		span = Camera.scaled(view.span, factor)
		prec = Camera.precision(span).max(view.re.prec)
		ratio = if (view.span.m == 0) 1.0 else (span.m / view.span.m).to_f64() * FloatExp.pow2_f64(span.e - view.span.e)
		{
			im: view.im.with_prec(prec).add(Camera.offset_by(view.span, anchor.y * (1.0 - ratio), prec)),
			re: view.re.with_prec(prec).add(Camera.offset_by(view.span, anchor.x * (1.0 - ratio), prec)),
			span,
		}
	}

	## Drag the picture by `dx` heights to the right and `dy` heights down.
	pan : Camera.View, F64, F64 -> Camera.View
	pan = |view, dx, dy| {
		prec = view.re.prec
		{
			..view,
			im: view.im.add(Camera.offset_by(view.span, dy, prec)),
			re: view.re.add(Camera.offset_by(view.span, 0.0 - dx, prec)),
		}
	}

	## `heights * span` as a number of `prec` limbs.
	offset_by : FloatExp, F64, U64 -> BigFloat
	offset_by = |span, heights, prec| Camera.number(heights * span.m.to_f64(), prec).mul_pow2(span.e.to_i64())

	## The size of one pixel of a surface `height` pixels high.
	step : Camera.View, U32 -> FloatExp
	step = |view, height| view.span.mul(FloatExp.from_f64(1.0 / height.max(1).to_f64()))

	## The kernel for a pixel size: F32 while F32 has the digits, then perturbation, then with
	## the bilinear approximation, which saves nothing above a pixel of about `2^-30`.
	method : FloatExp -> [Direct, Perturb, Bla]
	method = |pixel|
		if pixel.e >= -16 {
			Direct
		} else if pixel.e >= -30 {
			Perturb
		} else {
			Bla
		}

	## The iteration limit for a pixel size: more at each depth, at most 20000.
	limit : FloatExp -> U32
	limit = |pixel| (0 - pixel.e - 8).max(0).min(400).to_u32_wrap().times_wrap(50).plus_wrap(300).min(20000)

	## The magnification against `home`, as a power of ten.
	depth : Camera.View -> Str
	depth = |view| {
		tenths = ((1.585 - view.span.e.to_f64() - (view.span.m.to_f64() - 1.0)) * 0.30103).max(0.0)
		"1e${(tenths.floor_to_i64_try() ?? 0).to_str()}"
	}

	## The view center minus the center of `reference`, in pixels of size `pixel`: `x` right,
	## `y` up (`Render.Options.offset`).
	offset : Camera.Reference, Camera.View, FloatExp -> { x : F32, y : F32 }
	offset = |reference, view, pixel| {
		pixels = |d| {
			(m, e) = (d.to_floatexp().m, d.to_floatexp().e)
			if (m == 0) 0.0.F32 else FloatExp.from_parts({ m: m / pixel.m, e: e - pixel.e }).to_f64().to_f32_wrap()
		}
		{ x: pixels(view.re.sub(reference.re)), y: pixels(view.im.sub(reference.im)) }
	}

	## The largest `|dc|` of a `width` by `height` picture of `pixel`s whose center is `off`
	## pixels from the reference.
	reach : FloatExp, U32, U32, { x : F32, y : F32 } -> FloatExp
	reach = |pixel, width, height, off| {
		away = (off.x.to_f64() * off.x.to_f64() + off.y.to_f64() * off.y.to_f64()).sqrt()
		Bla.radius(pixel, width, height, 4).add(pixel.mul(FloatExp.from_f64(away)))
	}

	## Whether `reference` still serves `view` on a `width` by `height` surface: precise enough,
	## long enough, at most two surfaces away, and (with `table`) a table whose radius covers the
	## view and is not so wide that it skips nothing.
	fits : Camera.Reference, Camera.View, U32, U32, Bool -> Bool
	fits = |reference, view, width, height, table| {
		pixel = Camera.step(view, height)
		off = Camera.offset(reference, view, pixel)
		near = off.x.abs() <= (2 * width).to_f32() and off.y.abs() <= (2 * height).to_f32()
		covered = {
			need = Camera.reach(pixel, width, height, off)
			!reference.table.is_empty() and FloatExp.compare(need, reference.radius) != Greater and FloatExp.compare(reference.radius, need.mul_pow2(6)) != Greater
		}
		reference.re.prec >= Camera.precision(view.span) and reference.limit >= Camera.limit(pixel) and near and (!table or covered)
	}

	## The job input for a new reference at the center of `view`: the limit has room for some
	## zoom, and the table radius for some pan.
	request : Camera.View, U32, U32, Bool -> Camera.Request
	request = |view, width, height, table| {
		pixel = Camera.step(view, height)
		radius = Camera.reach(pixel, width, height, { x: 0, y: 0 }).mul_pow2(2)
		parts = |x| {
			p = Camera.precision(view.span).max(x.prec)
			y = x.with_prec(p)
			{ exp: y.exp, limbs: y.limbs, neg: y.neg, prec: p }
		}
		{ im: parts(view.im), limit: Camera.limit(pixel) + 500, radius_e: radius.e, radius_m: radius.m.to_bits(), re: parts(view.re), table }
	}

	## The `BigFloat` of its fields.
	big : Camera.Parts -> BigFloat
	big = |p| BigFloat.from_parts(p.neg, p.limbs, p.exp - (64 * p.prec).to_i64_wrap(), Bool.False, p.prec)

	## The orbit job: the reference orbit, and its table when asked for one.
	orbit_job : Camera.Request -> Camera.Answer
	orbit_job = |r| {
		orbit = Orbit.reference({ center_im: Camera.big(r.im), center_re: Camera.big(r.re), limit: r.limit, scale: FloatExp.zero })
		table = if (r.table) Bla.table(orbit, { m: F32.from_bits(r.radius_m), e: r.radius_e }) else []
		{ orbit, table }
	}

	## The reference that the answer of `orbit_job` for `request` gives.
	made : Camera.Request, Camera.Answer -> Camera.Reference
	made = |r, a| {
		im: Camera.big(r.im),
		limit: r.limit,
		orbit: a.orbit,
		radius: { m: F32.from_bits(r.radius_m), e: r.radius_e },
		re: Camera.big(r.re),
		table: a.table,
	}
}

# A span of 3 on a 300 pixel surface is shallow; deeper views take the other kernels.
expect Camera.method(Camera.step(Camera.home, 300)) == Direct and Camera.limit(Camera.step(Camera.home, 300)) == 300

expect Camera.method({ m: 1, e: -20 }) == Perturb and Camera.method({ m: 1, e: -31 }) == Bla and Camera.limit({ m: 1, e: -100 }) == 4900

expect Camera.precision({ m: 1, e: 0 }) == 2 and Camera.precision({ m: 1, e: -100 }) == 4

expect Camera.depth(Camera.home) == "1e0" and Camera.depth({ ..Camera.home, span: FloatExp.from_f64(3.0e-20) }) == "1e20"

# A zoom keeps the anchor where it is: its place in the plane does not change.
expect {
	at = |v| v.re.to_f64() + 0.25 * v.span.to_f64()
	zoomed = Camera.zoom(Camera.home, 0.5, { x: 0.25, y: 0 })
	(at(zoomed) - at(Camera.home)).abs() < 1.0e-12 and zoomed.span.to_f64() == 1.5
}

# A drag to the right shows what is left of the picture; a drag down what is above.
expect {
	moved = Camera.pan(Camera.home, 0.5, 0.5)
	(moved.re.to_f64() - -2.0).abs() < 1.0e-12 and (moved.im.to_f64() - 1.5).abs() < 1.0e-12
}

# A reference serves a small pan and a zoom in, not a far view or a finer precision.
expect {
	view = { ..Camera.home, span: FloatExp.from_f64(1.0e-6) }
	request = Camera.request(view, 300, 200, Bool.False)
	reference = Camera.made(request, Camera.orbit_job(request))
	panned = Camera.pan(view, 0.5, 0)
	off = Camera.offset(reference, panned, Camera.step(panned, 200))
	(off.x + 100).abs() < 0.01
		and Camera.fits(reference, panned, 300, 200, Bool.False)
		and Camera.fits(reference, Camera.zoom(view, 0.5, { x: 0, y: 0 }), 300, 200, Bool.False)
		and !Camera.fits(reference, Camera.pan(view, 9, 0), 300, 200, Bool.False)
		and !Camera.fits(reference, Camera.zoom(view, 1.0e-30, { x: 0, y: 0 }), 300, 200, Bool.False)
}

# With a table, the radius must cover the view and not be far above it.
expect {
	view = { ..Camera.home, im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: FloatExp.from_f64(1.0e-30) }
	request = Camera.request(view, 64, 48, Bool.True)
	reference = Camera.made(request, Camera.orbit_job(request))
	Camera.fits(reference, view, 64, 48, Bool.True)
		and !Camera.fits(reference, Camera.zoom(view, 1.0e-4, { x: 0, y: 0 }), 64, 48, Bool.True)
		and !Camera.fits(reference, Camera.zoom(view, 100.0, { x: 0, y: 0 }), 64, 48, Bool.True)
}
