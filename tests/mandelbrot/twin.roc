# The CPU twin of a picture of examples/mandelbrot, for tests/e2e/mandelbrot_web.mjs: the
# kernel of `mandelbrot.Math` run to its end on the CPU and coloured, as hex RGBA on stdout.
#   twin WIDTH HEIGHT RE IM STEP_M_BITS STEP_E LIMIT direct|perturb [full] [ANCHOR_RE ANCHOR_IM] [xN]
# (the line of the app's `#shot`). With xN it is the mean of N samples of each pixel, as `Sampler` takes them.
# Pixel (WIDTH / 2, HEIGHT / 2) is the center, as the app draws (`Camera.grid_offset`).
#
# With the anchor (the app's `#drawn`), the reference orbit is that of the app, and so is the start of
# its series (`Series`): on a GPU that rounds as the CPU, every pixel is the same.
# Without it, the orbit is that of the center, and every iteration runs: a picture that shares only the
# view with the app's. Then two right pictures differ where the count of a pixel hangs on the last bits
# of its place (near the set, a pixel may span thousands of counts). Such a pixel has alpha 0 here: one that
# changes its colour when all are moved by about 1/256 of a pixel (`nudges`). All others must be the same,
# on any GPU. `steady`: the same with an anchor.
#
# `unskipped`: no start from the series, as the app draws once its self-check found a picture wrong.
# `job`: not the picture but the dispatches that draw it (`job_of`).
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
	job = words_of_line.contains("job")
	args = words_of_line.keep_if(|a| !["full", "job", "steady", "unskipped"].contains(a) and !a.starts_with("x"))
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
	points = if (perturb) Orbit.points({ ..view, center_im: anchor.im, center_re: anchor.re, limit: limit + 500 }) else []
	orbit = Orbit.bytes(points)
	shallow = perturb and anchored and Camera.method(pixel) == Perturb
	entries = if (shallow and !words_of_line.contains("unskipped")) Series.bytes(Series.entries(points)) else []
	# The parameters of the step kernel for all turns of the picture or of a tile (`Sampler.tile`).
	params_of = |grid|
		if perturb {
			first = Series.start(entries, { limit, reach: Camera.reach(pixel, width, grid.height, grid.offset), step: pixel })
			Cpu.perturb_params_bytes({ ..Cpu.perturb_view, bla: 0, block: 1, chunk: limit, height: grid.height, limit, off_x: grid.offset.x, off_y: grid.offset.y, orbit_len: (orbit.len() // 12).to_u32_wrap(), s1i: first.s1i, s1r: first.s1r, s2i: first.s2i, s2r: first.s2r, s3i: first.s3i, s3r: first.s3r, shrink: first.shrink, skip: first.skip, step_e: pixel.e, step_m: pixel.m, width })
		} else {
			Cpu.direct_params_bytes({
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
		}
	# The states after `limit` turns, from the first ones.
	solve = |grid, states, pixels|
		if !perturb {
			Cpu.direct(params_of(grid), states, pixels)
		} else if shallow {
			Cpu.shallow(params_of(grid), Orbit.plain(orbit), states, pixels)
		} else {
			Cpu.perturb(orbit, params_of(grid), states, [], pixels)
		}
	picture = { anchor, block: 1, height, kind: if (perturb) Perturb else Direct, offset: off, points: 0, room: { capacity: 0, next: {}, now: {}, under: {} }, view, width }
	if job {
		reads = if (shallow) [Orbit.plain(orbit)] else if (perturb) [orbit, Orbit.plain(orbit), List.repeat(0, 32)] else []
		step = if (shallow) "shallow" else if (perturb) "perturb" else "direct"
		return Stdout.line!(job_of(picture, { full, params_of, reads, samples, step }))
	}
	colours = |by| {
		moved = { ..picture, offset: { x: off.x + by.x, y: off.y + by.y } }
		words = solve(moved, List.repeat(0, count * (if (perturb) 24 else 16)), count)
		if (samples > 1) smoothed(moved, words, samples, solve) else Cpu.picture({ full, height, limit, perturb, width }, words)
	}
	own = colours({ x: 0, y: 0 })
	rgba = if (anchored and !words_of_line.contains("steady")) own else steady(own, nudges.map(colours))
	Stdout.line!(hex(rgba))
}

# Three ways to move every pixel by about 1/256 of a pixel, which is more than rounding does: against an
# iteration in quad precision, F32 moved half of the pixels of a sea horse view by less than 1/20000 of a pixel
# and 99% by less than 1/400, on the CPU and on a GPU.
nudges : List({ x : F32, y : F32 })
nudges = [{ x: 0.00390625, y: 0.001953125 }, { x: -0.001953125, y: 0.00390625 }, { x: -0.00390625, y: -0.00390625 }]

# `rgba` with alpha 0 for each pixel that has another colour (by more than 2 of 255) in one of `others`.
steady : List(U8), List(List(U8)) -> List(U8)
steady = |rgba, others|
	rgba.map_with_index(
		|value, i| {
			if i % 4 != 3 {
				return value
			}
			near = |other| [1.U64, 2, 3].all(
				|back| {
					a = rgba.get(i - back) ?? 0
					b = other.get(i - back) ?? 0
					(if (a > b) a - b else b - a) <= 2
				},
			)
			if (others.all(near)) value else 0
		},
	)

hex : List(U8) -> Str
hex = |bytes| {
	digits = "0123456789abcdef".to_utf8()
	Str.from_utf8(bytes.fold(List.with_capacity(bytes.len() * 2), |out, b| out.append(digits.get((b // 16).to_u64()) ?? 0).append(digits.get((b % 16).to_u64()) ?? 0))) ?? ""
}

# The same picture as dispatches of the kernels, for a page that runs them on its GPU: each pixel
# from nothing, all turns in one dispatch. A line `name = <hex>` is a buffer with these bytes, `name : <size>` one of
# zeros, and `run <kernel> <items> <buffer>...` a dispatch with the buffers in the order of its slots
# (`-`: the surface; the output is the last one).
job_of : Render.Picture({}), { full : Bool, params_of : (Render.Picture({}) -> List(U8)), reads : List(List(U8)), samples : U32, step : Str } -> Str
job_of = |picture, { full, params_of, reads, samples, step }| {
	all = Sampler.params(picture)
	width = picture.width
	size = |rows| (rows * width * all.stride * 4).to_str()
	# `perturb` has its parameters between the orbit and the rest.
	binds = |params, from, to|
		if (step == "perturb") "read0 ${params} read1 ${from} read2 ${to}" else if (step == "shallow") "${params} read0 ${from} ${to}" else "${params} ${from} ${to}"
	place = Cpu.grid_params_bytes({ block: 1, grid_height: picture.height, grid_width: width, limit: all.limit, look: if (full) 1 else 0, n_word: all.n_word, ratio: 1, reuse: 0, shift_x: 0, shift_y: 0, stride: all.stride, width })
	scene = [1.U32, 2, 3, 4, 5].fold(place, |bytes, _| bytes.concat(Cpu.grid_params_bytes(Cpu.no_grid(width))))
	pixels = |rows| (rows * width).to_str()
	first = reads.map_with_index(|bytes, i| "read${i.to_str()} = ${hex(bytes)}").concat([
		"step = ${hex(params_of(picture))}",
		"zero : ${size(picture.height)}",
		"states : ${size(picture.height)}",
		"run ${step} ${pixels(picture.height)} ${binds("step", "zero", "states")}",
	])
	last =
		if samples <= 1 {
			["none : 4", "scene = ${hex(scene)}", "run colour ${pixels(picture.height)} none none none none none scene states -"]
		} else {
			strips = Samples.strips(picture.height)
			tiles = { capacity: 0, next: {}, now: {} }
			params = |p| hex(Cpu.sample_params_bytes(p))
			parts = strips.map_with_index(
				|strip, n| {
					s = n.to_str()
					sum = |k| "sum${s}_${(k % 2.U32).to_str()}"
					start = [
						"${sum(0)} : ${pixels(strip.rows * 8)}",
						"${sum(1)} : ${pixels(strip.rows * 8)}",
						"tile${s} : ${size(strip.height)}",
						"done${s} : ${size(strip.height)}",
						"own${s} = ${params({ ..all, rows: strip.rows, top: strip.from })}",
						"first${s} = ${params({ ..all, rows: strip.height, top: strip.top })}",
						"more${s} = ${params({ ..all, count: 1, height: strip.height, rows: strip.rows, top: strip.from - strip.top })}",
						"run gather ${pixels(strip.rows)} own${s} ${sum(0)} states ${sum(1)}",
					]
					[1.U32, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15].take_first((samples - 1).to_u64()).fold(
						start,
						|lines, k| {
							by = "step${s}_${k.to_str()}"
							lines.concat([
								"${by} = ${hex(params_of(Sampler.tile(picture, strip, Samples.shift(k), tiles)))}",
								"run flat ${pixels(strip.height * all.stride)} first${s} states tile${s}",
								"run ${step} ${pixels(strip.height)} ${binds(by, "tile${s}", "done${s}")}",
								"run gather ${pixels(strip.rows)} more${s} ${sum(k)} done${s} ${sum(k + 1)}",
							])
						},
					)
				},
			)
			shown = strips.map_with_index(|_, n| "sum${n.to_str()}_${(samples % 2).to_str()}")
			four = [0.U64, 1, 2, 3].map(|n| shown.get(n) ?? "sum0_0")
			parts.join().concat(["mean = ${params({ ..all, count: samples, rows: Samples.strip_rows(picture.height) })}", "run resolve ${pixels(picture.height)} mean ${Str.join_with(four, " ")} -"])
		}
	Str.join_with(first.concat(last), "\n")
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
