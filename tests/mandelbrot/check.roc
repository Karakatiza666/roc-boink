# The measurements behind `mandelbrot.Check`: three rows of a 1920 by 1080 view, on the CPU twins of
# the kernels, with what the app skips and without. For each view it prints how many pixels differ
# from the rows with nothing skipped:
#   - a sound table (or series), and ones made wrong on purpose, which the check must find;
#   - `floatexp`: the orbit in floatexp against the F32 orbit of `shallow`;
#   - `orbit F32`: perturbation all in F64, with the orbit in F64 against each point rounded to the
#     nearest F32. At `2^-342` that is WRONG, so `Orbit.points` does not round so.
# Usage, from the repo root: roc build --opt=speed tests/mandelbrot/check.roc --output=<dir>/check && <dir>/check [name]
# (a name: only the views that have it).
app [main!] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.1/8pNJi8Y5LVPb2xhzW3pax5EVSuKXzYfCHZqpDSMTfoUw.tar.zst",
	floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.OsStr
import pf.Stdout
import bigfloat.BigFloat
import floatexp.FloatExp
import floatexp.Complex
import mandelbrot.Bla
import mandelbrot.Camera
import mandelbrot.Check
import mandelbrot.Cpu
import mandelbrot.Math
import mandelbrot.Orbit
import mandelbrot.Paint
import mandelbrot.Series

width : U32
width = 1920

height : U32
height = 1080

spiral_re : Str
spiral_re = "-0.77661059259970185656403950255299474932817032143986600096924365785204686090459870878696142803205041429132937443851811918717"

spiral_im : Str
spiral_im = "0.134608961675028166056737270233057809541187496220403617339979232755439969261824346863746737537208675713465421561764115586677"

# A name, the center, the exponent of the size of a pixel.
views : List({ name : Str, re : Str, im : Str, e : I32 })
views = [
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -40 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -46 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -52 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -58 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -60 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -90 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -142 },
	{ name: "spiral", re: spiral_re, im: spiral_im, e: -342 },
	{ name: "seahorse", re: "-0.743643887037151", im: "0.13182590420533", e: -30 },
	{ name: "seahorse", re: "-0.743643887037151", im: "0.13182590420533", e: -46 },
	{ name: "seahorse", re: "-0.743643887037151", im: "0.13182590420533", e: -56 },
	{ name: "elephant", re: "0.001643721971153", im: "-0.822467633298876", e: -40 },
	{ name: "elephant", re: "0.001643721971153", im: "-0.822467633298876", e: -56 },
	{ name: "feigenbaum", re: "-1.40115518909205060052", im: "0", e: -58 },
	{ name: "feigenbaum", re: "-1.40115518909205060052", im: "0", e: -100 },
	{ name: "i", re: "0", im: "1", e: -46 },
	{ name: "i", re: "0", im: "1", e: -109 },
]

main! = |raw_args| {
	only = raw_args.map(|a| OsStr.to_str_try(a) ?? "").first() ?? ""
	for v in views {
		if only.is_empty() or v.name == only {
			_ = Stdout.line!(measure(v))
		}
	}
	Ok({})
}

measure : { name : Str, re : Str, im : Str, e : I32 } -> Str
measure = |v| {
	pixel : FloatExp
	pixel = { m: 1, e: v.e }
	span = pixel.times(FloatExp.from_f64(height.to_f64()))
	prec = Camera.precision(span)
	big = |t| BigFloat.from_str(t, prec) ?? BigFloat.zero(prec)
	limit = Camera.limit(pixel)
	points = Orbit.points({ center_im: big(v.im), center_re: big(v.re), limit: limit + 500, scale: FloatExp.zero })
	orbit = Orbit.bytes(points)
	plain = Orbit.plain(orbit)
	off = Camera.grid_offset({ x: 0, y: 0 }, width, height)
	rows = Check.rows(height)
	count = width.to_u64()
	zeros = List.repeat(0, count * 24)
	starts = Bla.starts(points.len())
	# The words of the three rows: with `shallow` or `perturb`, a table of this many entries, and a series.
	at = |deep, table, series, by| rows.fold(
		[],
		|out, row| {
			up = height.to_f32() * 0.5 - row.to_f32() - 0.5
			offset = { x: off.x + by.x, y: off.y + up + by.y }
			bla = if (table.is_empty()) 0 else starts.to_u32_wrap()
			first = Series.start(series, { limit, reach: Camera.reach(pixel, width, height, off), step: pixel })
			params = Cpu.perturb_params_bytes({ ..Cpu.perturb_view, bla, block: 1, chunk: limit, fresh: 1, height: 1, limit, off_x: offset.x, off_y: offset.y, orbit_len: points.len().to_u32_wrap(), s1i: first.s1i, s1r: first.s1r, s2i: first.s2i, s2r: first.s2r, s3i: first.s3i, s3r: first.s3r, shrink: first.shrink, skip: first.skip, step_e: pixel.e, step_m: pixel.m, width })
			states = if (deep) Cpu.perturb(orbit, params, zeros, table, count) else Cpu.shallow(params, plain, zeros, count)
			out.concat(Check.words(states))
		},
	)
	solve = |deep, table, series| at(deep, table, series, { x: 0, y: 0 })
	skipping = Camera.method(pixel) == Bla
	# As `Render.sources!` takes the kernel with nothing skipped.
	truth = solve(v.e < -60, [], [])
	# The two moves of `Check.run!`.
	moved = at(v.e < -60, [], [], Check.moves.get(0) ?? { x: 0, y: 0 })
	back = at(v.e < -60, [], [], Check.moves.get(1) ?? { x: 0, y: 0 })
	line = |what, words| "  ${what}: ${apart(truth, words)}; ${verdict(truth, [moved, back], words)}"
	variants =
		if skipping {
			radius = Camera.reach(pixel, width, height, { x: 0, y: 0 }).times_pow2(Camera.widening(pixel))
			made = |dc, more| {
				steps = Bla.steps(points, dc).map(|s| { ..s, r: s.r.times_pow2(more) })
				Bla.bytes(steps.drop_first(Bla.entries(starts) - Bla.stored(starts)))
			}
			other_table = |dc| {
				center = big(v.re).plus(Camera.number(pixel.to_f64() * 300.0, prec))
				own = Orbit.points({ center_im: big(v.im), center_re: center, limit: limit + 500, scale: FloatExp.zero }).take_first(points.len())
				padded = own.concat(List.repeat(own.last() ?? Complex.zero, points.len() - own.len()))
				Bla.table(Orbit.bytes(padded), dc)
			}
			[
				line("sound table", solve(Bool.True, made(radius, 0), [])),
				line("steps hold 2^4 too long (epsilon 2^-20)", solve(Bool.True, made(radius, 4), [])),
				line("steps hold 2^8 too long", solve(Bool.True, made(radius, 8), [])),
				line("steps hold 2^12 too long", solve(Bool.True, made(radius, 12), [])),
				line("steps hold 2^20 too long", solve(Bool.True, made(radius, 20), [])),
				line("table of another orbit", solve(Bool.True, other_table(radius), [])),
				line("table for a dc 2^-30 of the view", solve(Bool.True, made(radius.times_pow2(-30), 0), [])),
			]
		} else {
			series = |part| Series.bytes(Series.entries_of(points, part))
			skip = |bytes| Series.start(bytes, { limit, reach: Camera.reach(pixel, width, height, off), step: pixel }).skip.to_str()
			sound = series(Series.epsilon)
			[
				line("sound series (skip ${skip(sound)})", solve(Bool.False, [], sound)),
				line("series drops 2^-14 (skip ${skip(series(6.103515625e-5))})", solve(Bool.False, [], series(6.103515625e-5))),
				line("series drops 2^-8 (skip ${skip(series(3.90625e-3))})", solve(Bool.False, [], series(3.90625e-3))),
				line("floatexp orbit", solve(Bool.True, [], [])),
			]
		}
	full = full_orbit(big(v.re), big(v.im), limit + 500)
	rounded = full.map(|z| { re: z.re.to_f32_wrap().to_f64(), im: z.im.to_f32_wrap().to_f64() })
	sampled = |from, by| rows.fold(
		[],
		|out, row| {
			var $out = out
			up = (height.to_f64() * 0.5 - row.to_f64()) * pixel.to_f64()
			for x in 0.U32..<width {
				$out = $out.append(double_word(from, { re: (x.to_f64() - width.to_f64() * 0.5 + by.x.to_f64()) * pixel.to_f64(), im: up + by.y.to_f64() * pixel.to_f64() }, limit))
			}
			$out
		},
	)
	doubles = |from| sampled(from, { x: 0, y: 0 })
	(full_words, rounded_words) = (doubles(full), doubles(rounded))
	escaped = full_words.keep_if(|w| w != Math.inside and w != 0).len()
	Str.join_with(
		["${v.name} 2^${v.e.to_str()}, limit ${limit.to_str()}, ${escaped.to_str()} of ${full_words.len().to_str()} pixels leave the disk"]
			.concat(variants)
			.concat(["  orbit F32 (all F64 else): ${apart(full_words, rounded_words)}; ${verdict(full_words, Check.moves.map(|by| sampled(full, by)), rounded_words)}"]),
		"\n",
	)
}

# What `Check` says of `got`.
verdict : List(U32), List(List(U32)), List(U32) -> Str
verdict = |truth, moved, got| {
	tally = Check.tally({ moved, shown: got, truth })
	"check ${tally.bad.to_str()} of ${tally.seen.to_str()} steady${if (Check.wrong(tally)) " WRONG" else ""}"
}

# How many pixels differ: by 1/16 of an iteration, by 1 and by 16; and of the steady ones.
apart : List(U32), List(U32) -> Str
apart = |truth, got| {
	var $near = 0.U64
	var $one = 0.U64
	var $far = 0.U64
	var $i = 0.U64
	for a in truth {
		b = got.get($i) ?? 0
		gap = if (a > b) a - b else b - a
		inside = (a == Math.inside) != (b == Math.inside)
		if inside or gap >= 4096 {
			$near = $near + 1
		}
		if inside or gap >= 65536 {
			$one = $one + 1
		}
		if inside or gap >= 1048576 {
			$far = $far + 1
		}
		$i = $i + 1
	}
	"${$near.to_str()}/${$one.to_str()}/${$far.to_str()}"
}

full_orbit : BigFloat, BigFloat, U32 -> List({ re : F64, im : F64 })
full_orbit = |re, im, limit| {
	four = BigFloat.from_u64(4, re.precision())
	var $x = BigFloat.zero(re.precision())
	var $y = BigFloat.zero(re.precision())
	var $out = [{ re: 0.0.F64, im: 0.0.F64 }]
	var $n = 0.U32
	while $n < limit {
		cross = $x.times($y)
		next = $x.square().minus($y.square()).plus(re)
		$y = cross.plus(cross).plus(im)
		$x = next
		$out = $out.append({ re: $x.to_f64(), im: $y.to_f64() })
		if $x.square().plus($y.square()).order_relative_to(four) == After {
			break
		}
		$n = $n + 1
	}
	$out
}

# Perturbation with rebasing all in F64: the word of a pixel, or inside.
double_word : List({ re : F64, im : F64 }), { re : F64, im : F64 }, U32 -> U32
double_word = |orbit, dc, limit| {
	last = orbit.len() - 1
	var $x = 0.0.F64
	var $y = 0.0.F64
	var $k = 0.U64
	var $n = 0.U32
	var $z = orbit.get(0) ?? { re: 0, im: 0 }
	while $n < limit {
		r = $z.re + $z.re + $x
		i = $z.im + $z.im + $y
		nx = r * $x - i * $y + dc.re
		ny = r * $y + i * $x + dc.im
		$k = $k + 1
		$n = $n + 1
		$z = orbit.get($k) ?? { re: 0, im: 0 }
		fr = $z.re + nx
		fi = $z.im + ny
		size = fr * fr + fi * fi
		if size > 256 {
			fraction = Paint.log2(Paint.log2(size.to_f32_wrap())).to_f64()
			return (((($n + 4).to_f64() - fraction) * 65536).floor_to_i64_try() ?? 0).to_u32_wrap()
		}
		if size < nx * nx + ny * ny or $k >= last {
			$x = fr
			$y = fi
			$k = 0
			$z = { re: 0, im: 0 }
		} else {
			$x = nx
			$y = ny
		}
	}
	Math.inside
}
