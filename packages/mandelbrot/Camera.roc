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

	## The reference orbit of one view (`orbit`, in F32 as `plain`, and its `table`, empty for none), with what
	## `fits` needs: the center it was made at, its iteration limit and the radius of the
	## largest `dc` of the table.
	Reference : { im : BigFloat, limit : U32, orbit : List(U8), plain : List(U8), radius : FloatExp, re : BigFloat, table : List(U8) }

	## The input of the orbit job: builtins only, so a message codec takes it.
	Request : { im : Camera.Parts, limit : U32, radius_e : I32, radius_m : U32, re : Camera.Parts, table : Bool }

	## The fields of a `BigFloat`.
	Parts : { exp : I64, limbs : List(U64), neg : Bool, prec : U64 }

	## The answer of the orbit job: the orbit bytes (`Orbit.bytes`, `Orbit.plain`) and the table bytes.
	Answer : { orbit : List(U8), plain : List(U8), table : List(U8) }

	## The whole set, 3 units high.
	home : Camera.View
	home = { im: Camera.number(0.0, 2), re: Camera.number(-0.5, 2), span: FloatExp.from_f64(3.0) }

	## `x` in `prec` limbs; zero for a value that is not finite.
	number : F64, U64 -> BigFloat
	number = |x, prec| BigFloat.from_f64(x, prec) ?? BigFloat.zero(prec)

	## The limbs that a center needs at `span`: 40 bits below a pixel of a 4K surface.
	precision : FloatExp -> U64
	precision = |span| (0 - span.e).max(0).to_u64_wrap().plus_wrap(40).div_trunc_by(64) + 2

	## `x * factor`, or `x` when that is out of range: 8 and more, or below `2^-4000`. So a zoom
	## by 2 always gives a pixel of half or twice the size, and the grids share points.
	scaled : FloatExp, F64 -> FloatExp
	scaled = |span, factor| {
		next = span.times(FloatExp.from_f64(factor))
		if next.e >= 3 or next.e < -4000 {
			span
		} else {
			next
		}
	}

	## Zoom by `factor` (below 1 is in) on a surface `height` pixels high. The point `anchor`,
	## in whole pixels right of and above the middle of the picture, stays where it is. With a
	## `factor` of 0.5 or 2, the pixels of one view that lie on pixels of the other are exactly
	## the same points: a quarter of the new picture, or of the old one.
	zoom : Camera.View, U32, F64, { x : F64, y : F64 } -> Camera.View
	zoom = |view, height, factor, anchor| {
		span = Camera.scaled(view.span, factor)
		if span == view.span {
			return view
		}
		prec = Camera.precision(span).max(view.re.precision())
		wide = { im: view.im.with_precision(prec), re: view.re.with_precision(prec), span: view.span }
		{ ..Camera.pan(wide, height, anchor.x * (factor - 1.0), anchor.y * (1.0 - factor)), span }
	}

	## Drag the picture by `dx` pixels to the right and `dy` pixels down, on a surface `height`
	## pixels high. After whole pixels, every pixel is exactly a point of the old picture.
	pan : Camera.View, U32, F64, F64 -> Camera.View
	pan = |view, height, dx, dy| {
		pixel = Camera.step(view, height)
		prec = view.re.precision()
		by = |count| Camera.number(count * pixel.m.to_f64(), prec).times_pow2(pixel.e.to_i64())
		{ ..view, im: view.im.plus(by(dy)), re: view.re.minus(by(dx)) }
	}

	## The size of one pixel of a surface `height` pixels high.
	step : Camera.View, U32 -> FloatExp
	step = |view, height| view.span.times(FloatExp.from_f64(1.0 / height.max(1).to_f64()))

	## The kernel for a pixel size: F32 while F32 has the digits, then perturbation, then with
	## the bilinear approximation, which costs more than it saves above a pixel of `2^-52` (the
	## kernel without it, `Math.shallow`, is several times faster a turn).
	method : FloatExp -> [Direct, Perturb, Bla]
	method = |pixel|
		if pixel.e >= -16 {
			Direct
		} else if pixel.e >= -52 {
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

	## `d` in pixels of size `pixel`: exact for a number of pixels that an `F64` holds.
	pixels : BigFloat, FloatExp -> F64
	pixels = |d, pixel| d.times_pow2(0 - pixel.e.to_i64()).to_f64() / pixel.m.to_f64()

	## The view center minus the center of `reference`, in pixels of size `pixel`: `x` right,
	## `y` up.
	offset : { im : BigFloat, re : BigFloat, .. }, Camera.View, FloatExp -> { x : F32, y : F32 }
	offset = |reference, view, pixel| {
		x: Camera.pixels(view.re.minus(reference.re), pixel).to_f32_wrap(),
		y: Camera.pixels(view.im.minus(reference.im), pixel).to_f32_wrap(),
	}

	## `offset` for a kernel that draws `width` by `height` pixels (`Render.Picture.offset`):
	## with it, pixel `(width // 2, height // 2)` is the view center itself. The kernels put the
	## center between two pixels of an even size, where a zoom by 2 would share no point.
	grid_offset : { x : F32, y : F32 }, U32, U32 -> { x : F32, y : F32 }
	grid_offset = |off, width, height| {
		x: if (width.rem_by(2) == 0) off.x - 0.5 else off.x,
		y: if (height.rem_by(2) == 0) off.y + 0.5 else off.y,
	}

	## The farthest that a view center may be from its reference, in pixels: a `dc` in `F32` is
	## then right to 1/1000 of a pixel.
	far : F32
	far = 16384

	near : { x : F32, y : F32 } -> Bool
	near = |off| off.x.abs() <= Camera.far and off.y.abs() <= Camera.far

	## The largest `|dc|` of a `width` by `height` picture of `pixel`s whose center is `off`
	## pixels from the reference.
	reach : FloatExp, U32, U32, { x : F32, y : F32 } -> FloatExp
	reach = |pixel, width, height, off| {
		away = (off.x.to_f64() * off.x.to_f64() + off.y.to_f64() * off.y.to_f64()).sqrt()
		Bla.radius(pixel, width, height, 4).plus(pixel.times(FloatExp.from_f64(away)))
	}

	## Whether `reference` still serves `view` on a `width` by `height` surface: precise enough,
	## long enough (or it left the disk), near enough (`far`), and (with `table`) a table whose
	## radius covers the view and is not so wide that it skips nothing.
	fits : Camera.Reference, Camera.View, U32, U32, Bool -> Bool
	fits = |reference, view, width, height, table| {
		pixel = Camera.step(view, height)
		off = Camera.offset(reference, view, pixel)
		covered = {
			need = Camera.reach(pixel, width, height, off)
			(!reference.table.is_empty() or Bla.stored(Bla.starts(Orbit.count(reference.orbit))) == 0) and FloatExp.order_relative_to(need, reference.radius) != After and FloatExp.order_relative_to(reference.radius, need.times_pow2(6)) != After
		}
		long = reference.limit >= Camera.limit(pixel) or Orbit.count(reference.orbit) <= reference.limit.to_u64()
		reference.re.precision() >= Camera.precision(view.span) and long and Camera.near(off) and (!table or covered)
	}

	## What a `reference` can do for a sketch of `view` when it does not fit (any more): the limit
	## that its orbit is long enough for, and whether its table covers the view. `None` when it is
	## too far away or not precise enough.
	serves : Camera.Reference, Camera.View, U32, U32 -> [None, Some({ limit : U32, table : Bool })]
	serves = |reference, view, width, height| {
		pixel = Camera.step(view, height)
		off = Camera.offset(reference, view, pixel)
		if reference.re.precision() < Camera.precision(view.span) or !Camera.near(off) {
			return None
		}
		full = Camera.limit(pixel)
		escaped = Orbit.count(reference.orbit) <= reference.limit.to_u64()
		covered = !reference.table.is_empty() and FloatExp.order_relative_to(Camera.reach(pixel, width, height, off), reference.radius) != After
		Some({ limit: if (escaped) full else full.min(reference.limit), table: covered })
	}

	## The job input for a reference of `view`: the limit has room for some zoom, and the table
	## radius for some pan. A `kept` reference that is near keeps its center (and at least its
	## limit), so the state of every pixel stays good: only its orbit gets longer or more
	## precise, or its table another radius. Else the center is that of the view.
	request : Camera.View, U32, U32, Bool, [None, Some(Camera.Reference)] -> Camera.Request
	request = |view, width, height, table, kept| {
		pixel = Camera.step(view, height)
		(center, off, least) =
			match kept {
				Some(k) if Camera.near(Camera.offset(k, view, pixel)) => ({ im: k.im, re: k.re }, Camera.offset(k, view, pixel), k.limit)
				_ => ({ im: view.im, re: view.re }, { x: 0, y: 0 }, 0)
			}
		radius = Camera.reach(pixel, width, height, off).times_pow2(2)
		parts = |x| {
			p = Camera.precision(view.span).max(view.re.precision()).max(x.precision())
			y = x.with_precision(p).to_parts()
			{ exp: y.exp, limbs: y.mantissa, neg: y.neg, prec: p }
		}
		{ im: parts(center.im), limit: (Camera.limit(pixel) + 500).max(least), radius_e: radius.e, radius_m: radius.m.to_bits(), re: parts(center.re), table }
	}

	## The `BigFloat` of its fields.
	big : Camera.Parts -> BigFloat
	big = |p| BigFloat.from_parts({ neg: p.neg, mantissa: p.limbs, exp: p.exp }, p.prec)

	## The orbit job: the reference orbit, and its table when asked for one.
	orbit_job : Camera.Request -> Camera.Answer
	orbit_job = |r| {
		orbit = Orbit.reference({ center_im: Camera.big(r.im), center_re: Camera.big(r.re), limit: r.limit, scale: FloatExp.zero })
		table = if (r.table) Bla.table(orbit, { m: F32.from_bits(r.radius_m), e: r.radius_e }) else []
		{ orbit, plain: Orbit.plain(orbit), table }
	}

	## The bytes of an answer: the lengths of `orbit` and `plain` (4 bytes each), then the three
	## lists. A general codec reads them byte by byte, which takes longer than a frame.
	pack : Camera.Answer -> List(U8)
	pack = |a| {
		length = |list| {
			n = list.len()
			[1.U64, 256, 65536, 16777216].map(|part| (n // part % 256).to_u8_wrap())
		}
		length(a.orbit).concat(length(a.plain)).concat(a.orbit).concat(a.plain).concat(a.table)
	}

	unpack : List(U8) -> Camera.Answer
	unpack = |bytes| {
		length = |at| [3.U64, 2, 1, 0].fold(0.U64, |sum, i| sum * 256 + (bytes.get(at + i) ?? 0).to_u64())
		(orbit, plain) = (length(0), length(4))
		{
			orbit: bytes.sublist({ start: 8, len: orbit }),
			plain: bytes.sublist({ start: 8 + orbit, len: plain }),
			table: bytes.drop_first(8 + orbit + plain),
		}
	}

	## The reference that the answer of `orbit_job` for `request` gives.
	made : Camera.Request, Camera.Answer -> Camera.Reference
	made = |r, a| {
		im: Camera.big(r.im),
		limit: r.limit,
		orbit: a.orbit,
		plain: a.plain,
		radius: { m: F32.from_bits(r.radius_m), e: r.radius_e },
		re: Camera.big(r.re),
		table: a.table,
	}
}

# A span of 3 on a 300 pixel surface is shallow; deeper views take the other kernels.
expect Camera.method(Camera.step(Camera.home, 300)) == Direct and Camera.limit(Camera.step(Camera.home, 300)) == 300

expect Camera.method({ m: 1, e: -20 }) == Perturb and Camera.method({ m: 1, e: -53 }) == Bla and Camera.limit({ m: 1, e: -100 }) == 4900

expect Camera.precision({ m: 1, e: 0 }) == 2 and Camera.precision({ m: 1, e: -100 }) == 4

expect Camera.depth(Camera.home) == "1e0" and Camera.depth({ ..Camera.home, span: FloatExp.from_f64(3.0e-20) }) == "1e20"

expect {
	answer = { orbit: List.repeat(1, 70000), plain: List.repeat(2, 300), table: [3, 4] }
	Camera.unpack(Camera.pack(answer)) == answer and Camera.unpack(Camera.pack({ orbit: [], plain: [], table: [] })) == { orbit: [], plain: [], table: [] }
}

# A zoom keeps the anchor where it is: its place in the plane does not change.
expect {
	at = |v| v.re.to_f64() + 50 * Camera.step(v, 200).to_f64()
	zoomed = Camera.zoom(Camera.home, 200, 0.5, { x: 50, y: 0 })
	(at(zoomed) - at(Camera.home)).abs() < 1.0e-12 and zoomed.span.to_f64() == 1.5
}

# A drag to the right shows what is left of the picture; a drag down what is above.
expect {
	moved = Camera.pan(Camera.home, 256, 128, 128)
	(moved.re.to_f64() - -2.0).abs() < 1.0e-12 and (moved.im.to_f64() - 1.5).abs() < 1.0e-12
}

# Pans and zooms by 2 stay on whole pixels, exactly, however deep: a pan by 7 and 3 pixels, a zoom
# in at (31, -8), then the center is at 2 (-7, 3) + (31, -8) of the new pixels.
expect {
	view = { ..Camera.home, im: Camera.number(0.13182590420533, 4), re: Camera.number(-0.743643887037151, 4), span: FloatExp.from_f64(1.0e-30) }
	next = Camera.zoom(Camera.pan(view, 143, 7, 3), 143, 0.5, { x: 31, y: -8 })
	back = Camera.zoom(next, 143, 2.0, { x: 31, y: -8 })
	Camera.offset(view, next, Camera.step(next, 143)) == { x: 17, y: -2 } and Camera.offset(view, back, Camera.step(back, 143)) == { x: -7, y: 3 }
}

# The span stays in range, and there a zoom changes nothing.
expect {
	out = Camera.zoom(Camera.home, 100, 2.0, { x: 9, y: 9 })
	out.span.to_f64() == 6 and Camera.zoom(out, 100, 2.0, { x: 9, y: 9 }).re == out.re
}

expect Camera.grid_offset({ x: 3, y: 4 }, 8, 7) == { x: 2.5, y: 4 } and Camera.grid_offset({ x: 3, y: 4 }, 7, 8) == { x: 3, y: 4.5 }

# A reference serves a small pan and a zoom in, not a far view or a finer precision.
expect {
	view = { ..Camera.home, span: FloatExp.from_f64(1.0e-6) }
	request = Camera.request(view, 300, 200, Bool.False, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	panned = Camera.pan(view, 200, 100, 0)
	Camera.offset(reference, panned, Camera.step(panned, 200)) == { x: -100, y: 0 }
		and Camera.fits(reference, panned, 300, 200, Bool.False)
		and Camera.fits(reference, Camera.zoom(view, 200, 0.5, { x: 0, y: 0 }), 300, 200, Bool.False)
		and !Camera.fits(reference, Camera.pan(view, 200, 17000, 0), 300, 200, Bool.False)
		and !Camera.fits(reference, Camera.zoom(view, 200, 1.0e-30, { x: 0, y: 0 }), 300, 200, Bool.False)
}

# With a table, the radius must cover the view and not be far above it.
expect {
	view = { ..Camera.home, im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: FloatExp.from_f64(1.0e-30) }
	request = Camera.request(view, 64, 48, Bool.True, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	Camera.fits(reference, view, 64, 48, Bool.True)
		and !Camera.fits(reference, Camera.zoom(view, 48, 1.0e-4, { x: 0, y: 0 }), 64, 48, Bool.True)
		and !Camera.fits(reference, Camera.zoom(view, 48, 100.0, { x: 0, y: 0 }), 64, 48, Bool.True)
}

# A reference that is near but too short gets a longer orbit at its own center, which starts with
# the old one; a far one gives way to the center of the view.
expect {
	view = { ..Camera.home, im: Camera.number(0.0, 2), re: Camera.number(-0.75, 2), span: FloatExp.from_f64(1.0e-6) }
	first = Camera.request(view, 300, 200, Bool.False, None)
	reference = Camera.made(first, Camera.orbit_job(first))
	deep = Camera.zoom(Camera.pan(view, 200, 3, 0), 200, 0.00048828125, { x: 0, y: 0 })
	again = Camera.request(deep, 300, 200, Bool.False, Some(reference))
	longer = Camera.made(again, Camera.orbit_job(again))
	moved = Camera.request(Camera.pan(view, 200, 17000, 0), 300, 200, Bool.False, Some(reference))
	!Camera.fits(reference, deep, 300, 200, Bool.False)
		and longer.re == reference.re
		and longer.orbit.len() > reference.orbit.len()
		and longer.orbit.take_first(reference.orbit.len()) == reference.orbit
		and Camera.big(moved.re) != reference.re
}
