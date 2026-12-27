import bigfloat.BigFloat
import floatexp.FloatExp
import Bla
import Orbit
import Series

## The view of an explorer app: pan and zoom, the method and the iteration limit for a depth,
## the glide of a zoom and the inertia of a drag, and the reuse of a reference orbit. Pure, so every platform (and `roc test`) shares it.
Camera :: [].{

	## The center, in the precision of the depth, and the height of the picture in the plane.
	## The width follows from the shape of the surface.
	View : { im : BigFloat, re : BigFloat, span : FloatExp }

	## The reference orbit of one view (`orbit`, in F32 as `plain`, its `series`, and its `table`, empty for none), with what
	## `fits` needs: the center it was made at, its iteration limit and the radius of the
	## largest `dc` of the table.
	Reference : { im : BigFloat, limit : U32, orbit : List(U8), plain : List(U8), radius : FloatExp, re : BigFloat, series : List(U8), table : List(U8) }

	## The input of the orbit job: builtins only, so a message codec takes it.
	Request : { im : Camera.Parts, limit : U32, radius_e : I32, radius_m : U32, re : Camera.Parts, table : Bool }

	## The fields of a `BigFloat`.
	Parts : { exp : I64, limbs : List(U64), neg : Bool, prec : U64 }

	## The answer of the orbit job: the orbit bytes (`Orbit.bytes`, `Orbit.plain`), the series (`Series.bytes`) and the table bytes.
	Answer : { orbit : List(U8), plain : List(U8), series : List(U8), table : List(U8) }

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

	## The smallest pixel of `Math.shallow`, perturbation in F32 with no table, as a power of 2. It could draw `2^-60`; the samples and the
	## places between two levels keep some room to that.
	plain_to : I32
	plain_to = -58

	## The kernel for a pixel size: F32 while F32 has the digits, then perturbation in F32, then in floatexp with
	## the bilinear approximation. Down to `plain_to` the second is 3 to 4 times faster a pixel than the third, and no less exact.
	method : FloatExp -> [Direct, Perturb, Bla]
	method = |pixel|
		if pixel.e >= -16 {
			Direct
		} else if pixel.e >= Camera.plain_to {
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

	## The octaves of a notch of a mouse wheel (100 px). With a half, every second notch ends on the pixels of the next level.
	notch : F64
	notch = 0.5

	## The glide after the wheel turned by `dy` px, with `glide` (the zoom to go, in powers of 2,
	## above 0 is out) still to go: `notch` octaves for 100 px. A
	## turn the other way starts from here.
	turned : F64, F64 -> F64
	turned = |glide, dy| {
		by = dy * 0.01 * Camera.notch
		(if (glide * dy < 0) by else glide + by).max(-4).min(4)
	}

	## The part of `glide` to go in a frame `ms` after the last one, and what is left. It falls by
	## `e` every 170 ms, however long the frames are, and all of it goes when the rest is too
	## small to see.
	glided : F64, F64 -> { go : F64, left : F64 }
	glided = |glide, ms| {
		left = glide * decay(ms, 170)
		if (left.abs() < 0.01) { go: glide, left: 0 } else { go: glide - left, left }
	}

	## A pointer of a drag at one moment: the point, and the time of its event in ms.
	Sample : { time : F64, x : F64, y : F64 }

	## The inertia of a drag: the velocity of the picture in pixels of the surface per ms, right
	## and down, and the parts of a pixel that it has not moved yet.
	Fling : { rx : F64, ry : F64, vx : F64, vy : F64 }

	## No inertia.
	still : Camera.Fling
	still = { rx: 0, ry: 0, vx: 0, vy: 0 }

	coasting : Camera.Fling -> Bool
	coasting = |f| f.vx != 0 or f.vy != 0

	## The samples of a drag with `sample`, the newest: those of the last 100 ms.
	tracked : List(Camera.Sample), Camera.Sample -> List(Camera.Sample)
	tracked = |trail, sample| trail.keep_if(|s| sample.time - s.time <= 100).append(sample)

	## The inertia of a pointer that goes up at `time` after `trail` (`tracked`, points in CSS
	## px), on a surface with `density` pixels per CSS px: the velocity across the trail. None
	## for a pointer that rested (no move for 50 ms), for a trail shorter than 10 ms (no
	## velocity to tell) and for a slow one; at most 5 CSS px per ms.
	released : List(Camera.Sample), F64, F64 -> Camera.Fling
	released = |trail, time, density| {
		match (trail.first(), trail.last()) {
			(Ok(first), Ok(last)) => {
				span = last.time - first.time
				if time - last.time > 50 or span < 10 {
					return Camera.still
				}
				(vx, vy) = ((last.x - first.x) / span, (last.y - first.y) / span)
				speed = (vx * vx + vy * vy).sqrt()
				if speed < 0.1 {
					return Camera.still
				}
				scale = density * speed.min(5) / speed
				{ rx: 0, ry: 0, vx: vx * scale, vy: vy * scale }
			}
			_ => Camera.still
		}
	}

	## The move in whole pixels in a frame `ms` after the last one, and the inertia that is left.
	## The velocity falls by `e` every 220 ms, however long the frames are, and ends below 0.05
	## pixels per ms.
	coasted : Camera.Fling, F64 -> { dx : F64, dy : F64, left : Camera.Fling }
	coasted = |f, ms| {
		k = decay(ms, 220)
		(x, y) = (f.vx * 220 * (1 - k) + f.rx, f.vy * 220 * (1 - k) + f.ry)
		(dx, dy) = (whole(x), whole(y))
		(vx, vy) = (f.vx * k, f.vy * k)
		left = if ((vx * vx + vy * vy).sqrt() < 0.05) Camera.still else { rx: x - dx, ry: y - dy, vx, vy }
		{ dx, dy, left }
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

	## How much wider than the view (`reach`) the table of a new reference is, in powers of 2:
	## room for 20 octaves of zoom out, but never wider than the view at a pixel of `2^plain_to`, where
	## the table stops being used. A wider radius only makes entries hold less often, and costs
	## next to nothing while the absolute radius is far below `2^-40`. At least 2 for pans.
	widening : FloatExp -> I32
	widening = |pixel| (Camera.plain_to - pixel.e).max(2).min(20)

	## Whether `reference` still serves `view` on a `width` by `height` surface: precise enough,
	## long enough (or it left the disk), near enough (`far`), and (with `table`) a table whose
	## radius covers the view and is not more than `2^22` above it, where it would skip much less.
	fits : Camera.Reference, Camera.View, U32, U32, Bool -> Bool
	fits = |reference, view, width, height, table| {
		pixel = Camera.step(view, height)
		off = Camera.offset(reference, view, pixel)
		covered = {
			need = Camera.reach(pixel, width, height, off)
			(!reference.table.is_empty() or Bla.stored(Bla.starts(Orbit.count(reference.orbit))) == 0) and FloatExp.order_relative_to(need, reference.radius) != After and FloatExp.order_relative_to(reference.radius, need.times_pow2(22)) != After
		}
		Camera.holds(reference, view, height) and (!table or covered)
	}

	## Whether the orbit of `reference` serves `view`, whatever its table: precise enough, long
	## enough (or it left the disk) and near enough (`far`).
	holds : Camera.Reference, Camera.View, U32 -> Bool
	holds = |reference, view, height| {
		pixel = Camera.step(view, height)
		long = reference.limit >= Camera.limit(pixel) or Orbit.count(reference.orbit) <= reference.limit.to_u64()
		reference.re.precision() >= Camera.precision(view.span) and long and Camera.near(Camera.offset(reference, view, pixel))
	}

	## Whether a moving view should ask for a new reference: it does not fit, or its table has
	## fewer than 2 octaves of zoom out left while the view would still take a table after them
	## (`method`), so that the new one is there before the old one fails.
	wants : Camera.Reference, Camera.View, U32, U32, Bool -> Bool
	wants = |reference, view, width, height, table| {
		pixel = Camera.step(view, height)
		ending = table and pixel.e < Camera.plain_to - 2 and {
			need = Camera.reach(pixel, width, height, Camera.offset(reference, view, pixel))
			FloatExp.order_relative_to(need.times_pow2(2), reference.radius) == After
		}
		ending or !Camera.fits(reference, view, width, height, table)
	}

	## The input of the table job (`Bla.job`) for `view`, and the radius of the table that it
	## builds, when the orbit of `reference` serves the view (`holds`): then no new orbit is
	## needed. `None` when it does not.
	retable : Camera.Reference, Camera.View, U32, U32 -> [None, Some({ input : List(U8), radius : FloatExp })]
	retable = |reference, view, width, height| {
		if !Camera.holds(reference, view, height) {
			return None
		}
		pixel = Camera.step(view, height)
		radius = Camera.reach(pixel, width, height, Camera.offset(reference, view, pixel)).times_pow2(Camera.widening(pixel))
		Some({ input: Bla.input(reference.orbit, radius), radius })
	}

	## What a `reference` can do for a tile with `view` when it does not fit (any more): the limit
	## that its orbit is long enough for, and whether its table covers the view. `None` when it is
	## too far away or not precise enough: for a pixel of this size, however few of them the tile is high, as a low tile
	## needs no more digits than the picture that it is a part of.
	serves : Camera.Reference, Camera.View, U32, U32 -> [None, Some({ limit : U32, table : Bool })]
	serves = |reference, view, width, height| {
		pixel = Camera.step(view, height)
		off = Camera.offset(reference, view, pixel)
		if reference.re.precision() < Camera.precision(pixel.times_pow2(12)) or !Camera.near(off) {
			return None
		}
		full = Camera.limit(pixel)
		escaped = Orbit.count(reference.orbit) <= reference.limit.to_u64()
		covered = !reference.table.is_empty() and FloatExp.order_relative_to(Camera.reach(pixel, width, height, off), reference.radius) != After
		Some({ limit: if (escaped) full else full.min(reference.limit), table: covered })
	}

	## The job input for a reference of `view`: the limit has room for some zoom, and the table
	## radius (`widening`) for pans and a long zoom out. A `kept` reference that is near keeps its center (and at least its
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
		radius = Camera.reach(pixel, width, height, off).times_pow2(Camera.widening(pixel))
		parts = |x| {
			# Digits for 24 octaves of zoom in, as a tile ahead of the view must not wait for a new orbit.
			p = Camera.precision(view.span.times_pow2(-24)).max(view.re.precision()).max(x.precision())
			y = x.with_precision(p).to_parts()
			{ exp: y.exp, limbs: y.mantissa, neg: y.neg, prec: p }
		}
		{ im: parts(center.im), limit: (Camera.limit(pixel) + 500).max(least), radius_e: radius.e, radius_m: radius.m.to_bits(), re: parts(center.re), table }
	}

	## The `BigFloat` of its fields.
	big : Camera.Parts -> BigFloat
	big = |p| BigFloat.from_parts({ neg: p.neg, mantissa: p.limbs, exp: p.exp }, p.prec)

	## The orbit job: the reference orbit, its series, and its table when asked for one.
	orbit_job : Camera.Request -> Camera.Answer
	orbit_job = |r| {
		points = Orbit.points({ center_im: Camera.big(r.im), center_re: Camera.big(r.re), limit: r.limit, scale: FloatExp.zero })
		orbit = Orbit.bytes(points)
		table = if (r.table) Bla.table(orbit, { m: F32.from_bits(r.radius_m), e: r.radius_e }) else []
		{ orbit, plain: Orbit.plain(orbit), series: Series.bytes(Series.entries(points)), table }
	}

	## The bytes of an answer: the lengths of `orbit`, `plain` and `series` (4 bytes each), then the four
	## lists. A general codec reads them byte by byte, which takes longer than a frame.
	pack : Camera.Answer -> List(U8)
	pack = |a| {
		length = |list| {
			n = list.len()
			[1.U64, 256, 65536, 16777216].map(|part| (n // part % 256).to_u8_wrap())
		}
		length(a.orbit).concat(length(a.plain)).concat(length(a.series)).concat(a.orbit).concat(a.plain).concat(a.series).concat(a.table)
	}

	unpack : List(U8) -> Camera.Answer
	unpack = |bytes| {
		length = |at| [3.U64, 2, 1, 0].fold(0.U64, |sum, i| sum * 256 + (bytes.get(at + i) ?? 0).to_u64())
		(orbit, plain, series) = (length(0), length(4), length(8))
		{
			orbit: bytes.sublist({ start: 12, len: orbit }),
			plain: bytes.sublist({ start: 12 + orbit, len: plain }),
			series: bytes.sublist({ start: 12 + orbit + plain, len: series }),
			table: bytes.drop_first(12 + orbit + plain + series),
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
		series: a.series,
		table: a.table,
	}
}

# What is left of `1` after `ms` of a decay by `e` every `tau` ms.
decay : F64, F64 -> F64
decay = |ms, tau| (2.718281828459045.F64).pow((0 - ms) / tau)

# The nearest whole number.
whole : F64 -> F64
whole = |x| ((x + 0.5).floor_to_i64_try() ?? 0).to_f64()

# A notch is half a power of 2, adds to what is left, and a turn back starts from here.
expect Camera.turned(0, 100) == 0.5 and Camera.turned(0.25, 100) == 0.75 and Camera.turned(0.25, -100) == -0.5 and Camera.turned(3.9, 100) == 4

# A glide falls by `e` in 170 ms, in one frame or in many, and in the end all of it goes.
expect {
	run = |ms, frames| List.repeat(ms, frames).fold(
		{ gone: 0.0.F64, left: 1.0.F64 },
		|s, t| {
			step = Camera.glided(s.left, t)
			{ gone: s.gone + step.go, left: step.left }
		},
	)
	(one, ten, all) = (run(170, 1), run(17, 10), run(16.7, 100))
	(one.left - 0.36787944117).abs() < 1.0e-9 and (ten.left - one.left).abs() < 1.0e-9 and (ten.gone + ten.left - 1).abs() < 1.0e-9 and all.left == 0 and (all.gone - 1).abs() < 1.0e-9
}

# A release after moves of 10 px every 20 ms coasts at 0.5 px per ms (in pixels of the surface);
# not after a rest, for samples of one moment, for a slow pointer or for one sample.
expect {
	trail = [0.0.F64, 20, 40, 60, 80, 100, 120].fold([], |t, time| Camera.tracked(t, { time, x: time / 2, y: 0 }))
	fling = Camera.released(trail, 130, 2)
	at = |time, x| { time, x, y: 0.0.F64 }
	trail.len() == 6 and (fling.vx - 1).abs() < 1.0e-9 and fling.vy == 0 and Camera.coasting(fling)
		and !Camera.coasting(Camera.released(trail, 200, 2))
		and !Camera.coasting(Camera.released([at(5, 0), at(5, 40)], 5, 1))
		and !Camera.coasting(Camera.released([at(0, 0), at(100, 5)], 100, 1))
		and !Camera.coasting(Camera.released([at(0, 0)], 0, 1))
		and !Camera.coasting(Camera.released([], 0, 1))
		and (Camera.released([at(0, 0), at(20, 1000)], 20, 1).vx - 5).abs() < 1.0e-9
}

# The inertia moves whole pixels, about as far in long frames as in short ones, and ends.
expect {
	run = |ms, frames| List.repeat(ms, frames).fold(
		{ fling: { rx: 0.0.F64, ry: 0.0.F64, vx: 1.0.F64, vy: -0.5.F64 }, x: 0.0.F64, y: 0.0.F64 },
		|s, t| {
			step = Camera.coasted(s.fling, t)
			{ fling: step.left, x: s.x + step.dx, y: s.y + step.dy }
		},
	)
	(short, long, all) = (run(5, 88), run(40, 11), run(16, 200))
	(short.x - long.x).abs() <= 1 and (short.y - long.y).abs() <= 1 and (short.x - 220 * (1 - 0.1353352832)).abs() <= 1
		and short.x == (short.x.floor_to_i64_try() ?? 0).to_f64()
		and !Camera.coasting(all.fling) and all.x > 205 and all.x <= 220
}

# A span of 3 on a 300 pixel surface is shallow; deeper views take the other kernels.
expect Camera.method(Camera.step(Camera.home, 300)) == Direct and Camera.limit(Camera.step(Camera.home, 300)) == 300

expect Camera.method({ m: 1, e: -20 }) == Perturb and Camera.method({ m: 1, e: -58 }) == Perturb and Camera.method({ m: 1.99, e: -59 }) == Bla and Camera.limit({ m: 1, e: -100 }) == 4900

expect Camera.precision({ m: 1, e: 0 }) == 2 and Camera.precision({ m: 1, e: -100 }) == 4

expect Camera.depth(Camera.home) == "1e0" and Camera.depth({ ..Camera.home, span: FloatExp.from_f64(3.0e-20) }) == "1e20"

expect {
	answer = { orbit: List.repeat(1, 70000), plain: List.repeat(2, 300), series: [5, 6, 7], table: [3, 4] }
	Camera.unpack(Camera.pack(answer)) == answer and Camera.unpack(Camera.pack({ orbit: [], plain: [], series: [], table: [] })) == { orbit: [], plain: [], series: [], table: [] }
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

# The table of a request is `2^(-58 - e)` wider than the view, from `2^2` to `2^20`.
expect {
	widened = |e| {
		view = { ..Camera.home, span: { m: 1, e: e + 8 } }
		request = Camera.request(view, 256, 256, Bool.False, None)
		need = Camera.reach(Camera.step(view, 256), 256, 256, { x: 0, y: 0 })
		radius = { m: F32.from_bits(request.radius_m), e: request.radius_e }
		radius.e - need.e == Camera.widening(Camera.step(view, 256)) and radius.m == need.m
	}
	widened(-20) and widened(-59) and widened(-66) and widened(-78) and widened(-100)
		and Camera.widening({ m: 1, e: -20 }) == 2 and Camera.widening({ m: 1, e: -59 }) == 2 and Camera.widening({ m: 1, e: -66 }) == 8 and Camera.widening({ m: 1, e: -100 }) == 20 and Camera.widening({ m: 1, e: -400 }) == 20
}

# With a table, the radius must cover the view and be at most `2^22` above it: a zoom out of 19
# octaves keeps it, one of 21 does not, nor a zoom in of 3. A new one is wanted when 2 octaves
# are left.
expect {
	view = { ..Camera.home, im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: FloatExp.from_f64(1.0e-30) }
	request = Camera.request(view, 64, 48, Bool.True, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	out = |k| {
		var $v = view
		for _ in 0.U32..<k {
			$v = Camera.zoom($v, 48, 2.0, { x: 0, y: 0 })
		}
		$v
	}
	ins = |k| {
		var $v = view
		for _ in 0.U32..<k {
			$v = Camera.zoom($v, 48, 0.5, { x: 0, y: 0 })
		}
		$v
	}
	fits = |v| Camera.fits(reference, v, 64, 48, Bool.True)
	wants = |v| Camera.wants(reference, v, 64, 48, Bool.True)
	fits(view) and fits(out(19)) and !fits(out(21)) and fits(ins(2)) and !fits(ins(3))
		and !wants(view) and !wants(out(17)) and wants(out(19)) and wants(out(21))
		and !Camera.wants(reference, out(19), 64, 48, Bool.False)
}

# Above a pixel of `2^-60` nothing is asked early: the zoom out soon takes no table.
expect {
	view = { ..Camera.home, im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: { m: 1, e: -53 } }
	request = Camera.request(view, 64, 64, Bool.True, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	panned = Camera.pan(view, 64, 20, 0)
	Camera.step(view, 64).e == -59 and !Camera.wants(reference, view, 64, 64, Bool.True) and !Camera.wants(reference, panned, 64, 64, Bool.True)
}

# A new table at the same center needs no new orbit; a longer orbit or a far view does.
expect {
	view = { ..Camera.home, im: Camera.number(1.0, 4), re: Camera.number(0.0, 4), span: FloatExp.from_f64(1.0e-30) }
	request = Camera.request(view, 64, 48, Bool.True, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	wider = Camera.zoom(view, 48, 4.0, { x: 0, y: 0 })
	same = match Camera.retable(reference, wider, 64, 48) {
		Some({ input, radius }) => {
			table = Bla.job(input)
			made = { ..reference, radius, table }
			radius.e == reference.radius.e + 2 and table == Bla.table(reference.orbit, radius) and !table.is_empty() and Camera.fits(made, wider, 64, 48, Bool.True)
		}
		None => Bool.False
	}
	same
		and Camera.retable(reference, Camera.zoom(view, 48, 1.0e-6, { x: 0, y: 0 }), 64, 48) == None
		and Camera.retable(reference, Camera.pan(view, 48, 17000, 0), 64, 48) == None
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

# The orbit job gives the series with the orbit, and a longer orbit at the same center has the
# same entries first: a zoom takes a later one.
expect {
	view = { ..Camera.home, im: Camera.number(0.13182590420533, 3), re: Camera.number(-0.743643887037151, 3), span: { m: 1, e: -36 } }
	request = Camera.request(view, 1920, 1080, Bool.False, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	skip = |e| Series.start(reference.series, { limit: 2200, reach: { m: 1, e: e + 10 }, step: { m: 1, e } }).skip
	skip(-46) > 600 and skip(-40) > 0 and skip(-40) < skip(-46) and skip(-20) == 0
}

# The orbit of a view serves every part of it, also a strip a few pixels high: at any depth.
expect [-20.I32, -22, -23, -24, -25, -26, -27, -30].all(
	|e| {
		view = { ..Camera.home, span: { m: 1.5, e } }
		request = Camera.request(view, 300, 200, Bool.False, None)
		# With the digits of the view, and none to spare.
		have = Camera.made(request, { orbit: [], plain: [], series: [], table: [] })
		tight = { ..have, im: have.im.with_precision(Camera.precision(view.span)), re: have.re.with_precision(Camera.precision(view.span)) }
		pixel = Camera.step(view, 200)
		[1.U32, 3, 20, 200].all(|rows| Camera.serves(tight, { ..view, span: pixel.times(FloatExp.from_f64(rows.to_f64())) }, 300, rows) != None)
	},
)
