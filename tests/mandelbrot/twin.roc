# The CPU twin of a picture of examples/mandelbrot, for tests/e2e/mandelbrot_web.mjs: the
# kernel of `mandelbrot.Math` run to its end on the CPU and coloured, as hex RGBA on stdout.
#   twin WIDTH HEIGHT RE IM STEP_M_BITS STEP_E LIMIT direct|perturb [full] [ANCHOR_RE ANCHOR_IM] [xN]
# (the line of the app's `#shot`). With xN it is the mean of N samples of each pixel, as `Sampler` takes them. Pixel (WIDTH / 2, HEIGHT / 2) is the center, as the app draws
# (`Camera.grid_offset`). With the anchor (the app's `#drawn`), the reference orbit is that of the
# app, and so is the start of its series (`Series`); without it, the orbit is that of the center,
# and every iteration runs.
app [main!] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.1/8pNJi8Y5LVPb2xhzW3pax5EVSuKXzYfCHZqpDSMTfoUw.tar.zst",
	floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.OsStr
import pf.Stdout
import bigfloat.BigFloat
import mandelbrot.Camera
import mandelbrot.Cpu
import mandelbrot.Orbit
import mandelbrot.Render
import mandelbrot.Sampler
import mandelbrot.Samples
import mandelbrot.Series

main! = |raw_args| {
	words_of_line = raw_args.map(|a| OsStr.to_str_try(a) ?? "")
	# The last word of the app's `#shot` when its look is the full one.
	full = words_of_line.contains("full")
	samples = words_of_line.fold(1.U32, |n, a| if (a.starts_with("x")) U32.from_str(a.drop_prefix("x")) ?? n else n)
	args = words_of_line.keep_if(|a| a != "full" and !a.starts_with("x"))
	arg = |i| args.get(i) ?? ""
	number = |i| U64.from_str(arg(i)) ?? 0
	width = number(0).to_u32_wrap()
	height = number(1).to_u32_wrap()
	big = |i| BigFloat.from_str(arg(i), 8) ?? BigFloat.zero(8)
	pixel = { m: F32.from_bits(number(4).to_u32_wrap()), e: I64.from_str(arg(5)).map_ok(|x| x.to_i32_wrap()) ?? 0 }
	limit = number(6).to_u32_wrap()
	perturb = arg(7) == "perturb"
	view = { center_im: big(3), center_re: big(2), limit, scale: pixel }
	anchored = args.len() > 9
	anchor = { im: if (anchored) big(9) else big(3), re: if (anchored) big(8) else big(2) }
	off = Camera.grid_offset(Camera.offset(anchor, { im: big(3), re: big(2), span: pixel }, pixel), width, height)
	count = width.to_u64() * height.to_u64()
	# The states of the picture or of a tile (`Sampler.tile`) after `limit` turns, from its first ones.
	solve =
		if perturb {
			points = Orbit.points({ ..view, center_im: anchor.im, center_re: anchor.re, limit: limit + 500 })
			orbit = Orbit.bytes(points)
			shallow = anchored and Camera.method(pixel) == Perturb
			entries = if (shallow) Series.bytes(Series.entries(points)) else []
			|grid, states, pixels| {
				first = Series.start(entries, { limit, reach: Camera.reach(pixel, width, grid.height, grid.offset), step: pixel })
				params = Cpu.perturb_params_bytes({ ..Cpu.perturb_view, bla: 0, block: 1, chunk: limit, height: grid.height, limit, off_x: grid.offset.x, off_y: grid.offset.y, orbit_len: (orbit.len() // 12).to_u32_wrap(), s1i: first.s1i, s1r: first.s1r, s2i: first.s2i, s2r: first.s2r, s3i: first.s3i, s3r: first.s3r, shrink: first.shrink, skip: first.skip, step_e: pixel.e, step_m: pixel.m, width })
				if (shallow) Cpu.shallow(params, Orbit.plain(orbit), states, pixels) else Cpu.perturb(orbit, params, states, [], pixels)
			}
		} else {
			|grid, states, pixels| {
				params = Cpu.direct_params_bytes({
					block: 1,
					chunk: limit,
					ci: anchor.im.to_f64().to_f32_wrap(),
					cr: anchor.re.to_f64().to_f32_wrap(),
					fresh: 0,
					height: grid.height,
					limit,
					off_x: grid.offset.x,
					off_y: grid.offset.y,
					step: pixel.to_f64().to_f32_wrap(),
					width,
				})
				Cpu.direct(params, states, pixels)
			}
		}
	picture = { anchor, block: 1, height, kind: if (perturb) Perturb else Direct, offset: off, points: 0, room: { capacity: 0, next: {}, now: {}, under: {} }, view, width }
	words = solve(picture, List.repeat(0, count * (if (perturb) 24 else 16)), count)
	rgba = if (samples > 1) smoothed(picture, words, samples, solve) else Cpu.picture({ full, height, limit, perturb, width }, words)
	digits = "0123456789abcdef".to_utf8()
	hex = rgba.fold(
		List.with_capacity(rgba.len() * 2),
		|out, b| out.append(digits.get((b // 16).to_u64()) ?? 0).append(digits.get((b % 16).to_u64()) ?? 0),
	)
	Stdout.line!(Str.from_utf8(hex) ?? "")?
	Ok({})
}

# The colours of the mean of `samples` samples, with the steps of `Sampler.run!`.
smoothed : Render.Picture({}), List(U8), U32, (Render.Picture({}), List(U8), U64 -> List(U8)) -> List(U8)
smoothed = |picture, words, samples, solve| {
	all = Sampler.params(picture)
	strips = Samples.strips(picture.height)
	pixels = |rows| (rows * picture.width).to_u64()
	tiles = { capacity: 0, next: {}, now: {} }
	sums = strips.map(
		|strip| {
			var $sum = Cpu.gather(Cpu.sample_params_bytes({ ..all, rows: strip.rows, top: strip.from }), [], words, pixels(strip.rows))
			for k in 1.U32..<samples {
				first = Cpu.flat(Cpu.sample_params_bytes({ ..all, rows: strip.height, top: strip.top }), words, pixels(strip.height) * all.stride.to_u64())
				states = solve(Sampler.tile(picture, strip, Samples.shift(k), tiles), first, pixels(strip.height))
				$sum = Cpu.gather(Cpu.sample_params_bytes({ ..all, count: 1, height: strip.height, rows: strip.rows, top: strip.from - strip.top }), $sum, states, pixels(strip.rows))
			}
			$sum
		},
	)
	Cpu.resolve(Cpu.sample_params_bytes({ ..all, count: samples, rows: Samples.strip_rows(picture.height) }), sums, pixels(picture.height))
}
