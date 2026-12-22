# The CPU twin of a picture of examples/mandelbrot, for tests/e2e/mandelbrot_web.mjs: the
# kernel of `mandelbrot.Math` run to its end on the CPU and coloured, as hex RGBA on stdout.
#   twin WIDTH HEIGHT RE IM STEP_M_BITS STEP_E LIMIT direct|perturb
# (the line of the app's `#shot`).
app [main!] {
	bigfloat: "../../packages/bigfloat/main.roc",
	floatexp: "../../packages/floatexp/main.roc",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "https://github.com/niclas-ahden/basic-cli/releases/download/0.33.0/Fq5bDZLSFweKhmVmrg3pQQykCJmvqZsmijkN9fLwARv2.tar.zst",
}

import pf.OsStr
import pf.Stdout
import bigfloat.BigFloat
import mandelbrot.Cpu
import mandelbrot.Orbit

main! = |raw_args| {
	args = raw_args.map(|a| OsStr.to_str_try(a) ?? "")
	arg = |i| args.get(i) ?? ""
	number = |i| U64.from_str(arg(i)) ?? 0
	width = number(0).to_u32_wrap()
	height = number(1).to_u32_wrap()
	big = |i| BigFloat.from_str(arg(i), 8) ?? BigFloat.zero(8)
	pixel = { m: F32.from_bits(number(4).to_u32_wrap()), e: I64.from_str(arg(5)).map_ok(|x| x.to_i32_wrap()) ?? 0 }
	limit = number(6).to_u32_wrap()
	perturb = arg(7) == "perturb"
	view = { center_im: big(3), center_re: big(2), limit, scale: pixel }
	count = width.to_u64() * height.to_u64()
	words =
		if perturb {
			orbit = Orbit.reference(view)
			params = Cpu.perturb_params_bytes({ bla: 0, chunk: limit, height, limit, off_x: 0, off_y: 0, orbit_len: (orbit.len() // 12).to_u32_wrap(), step_e: pixel.e, step_m: pixel.m, width })
			Cpu.perturb(orbit, params, List.repeat(0, count * 24), [], count)
		} else {
			params = Cpu.direct_params_bytes({
				chunk: limit,
				ci: view.center_im.to_f64().to_f32_wrap(),
				cr: view.center_re.to_f64().to_f32_wrap(),
				height,
				limit,
				step: pixel.to_f64().to_f32_wrap(),
				width,
			})
			Cpu.direct(params, List.repeat(0, count * 16), count)
		}
	colour = Cpu.colour_params_bytes({ grid_width: width, limit, n_word: if (perturb) 5 else 1, scale: 1, stride: if (perturb) 6 else 4, width })
	rgba = Cpu.colour(colour, words, count)
	digits = "0123456789abcdef".to_utf8()
	hex = rgba.fold(
		List.with_capacity(rgba.len() * 2),
		|out, b| out.append(digits.get((b // 16).to_u64()) ?? 0).append(digits.get((b % 16).to_u64()) ?? 0),
	)
	Stdout.line!(Str.from_utf8(hex) ?? "")?
	Ok({})
}
