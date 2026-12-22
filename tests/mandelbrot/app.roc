# `mandelbrot.Render.render!` on the CPU fake GPU (scripts/gpu-packages-test.sh): the picture
# of each view against the twin kernel run to the end, and against a direct iteration in F64
# or BigFloat (an implementation that shares no code with the kernels).
app [run!] {
	bigfloat: "../../packages/bigfloat/main.roc",
	floatexp: "../../packages/floatexp/main.roc",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "platform/main.roc",
}

import pf.Host
import bigfloat.BigFloat
import floatexp.FloatExp
import mandelbrot.Cpu
import mandelbrot.Orbit
import mandelbrot.Render
import Fake

# A grid, a view (`re` and `im` the center, `step` the size of a pixel), the method.
Case : {
	name : Str,
	width : U32,
	height : U32,
	re : F64,
	im : F64,
	step : F64,
	limit : U32,
	method : [Auto, Direct, Perturb],
	coarse : U32,
	chunk : U32,
	# Pixels of the picture that may differ from the reference.
	allowed : U64,
	reference : [Double, Big],
}

cases : List(Case)
cases = [
	{ name: "direct", width: 48, height: 32, re: -0.5, im: 0.0, step: 0.06, limit: 200, method: Auto, coarse: 4, chunk: 37, allowed: 8, reference: Double },
	{ name: "perturb shallow", width: 48, height: 32, re: -0.75, im: 0.1, step: 0.004, limit: 300, method: Perturb, coarse: 2, chunk: 64, allowed: 6, reference: Double },
	{ name: "perturb wide", width: 48, height: 32, re: -0.5, im: 0.0, step: 0.06, limit: 200, method: Perturb, coarse: 1, chunk: 200, allowed: 6, reference: Double },
	{ name: "perturb escaping center", width: 32, height: 24, re: 0.3, im: 0.55, step: 0.01, limit: 300, method: Perturb, coarse: 1, chunk: 300, allowed: 14, reference: Double },
	{ name: "perturb deep", width: 8, height: 6, re: 0.0, im: 1.0, step: 1.0e-50, limit: 300, method: Auto, coarse: 1, chunk: 50, allowed: 0, reference: Big },
]

run! : () => Str
run! = || {
	Host.cell_put!(0, Box.box(Fake.empty))
	var $report = []
	for c in cases {
		$report = $report.append(check!(c))
	}
	$report = $report.append(too_large!())
	Str.join_with($report, "")
}

view_of : Case -> Orbit.View
view_of = |c| {
	center_re: number(c.re),
	center_im: number(c.im),
	limit: c.limit,
	scale: FloatExp.from_f64(c.step),
}

number : F64 -> BigFloat
number = |x| BigFloat.from_f64(x, 5) ?? BigFloat.zero(5)

check! : Case => Str
check! = |c| {
	view = view_of(c)
	perturb = match c.method {
		Direct => Bool.False
		Perturb => Bool.True
		Auto => view.scale.e < -16
	}
	orbit = if (perturb) Orbit.reference(view) else []
	(gpu, surface) = Fake.start!(c.width, c.height)
	result = Render.render!(gpu, { surface, width: c.width, height: c.height }, view, orbit, { chunk: c.chunk, coarse: c.coarse, method: c.method })
	state = Fake.state!({})
	passes = match result {
		Ok(done) => done.passes
		Err(_) => 0
	}
	shown = state.surfaces.get(0) ?? []
	twin = twin_picture(c, view, orbit, perturb)
	reference = reference_picture(c)
	differ = differing(shown, reference)
	kind = if (perturb) "perturb" else "direct"
	problems = [
		if (result.is_ok()) "" else "render! failed",
		if (state.log.contains(kind)) "" else "not the ${kind} kernel",
		if (shown == twin) "" else "picture differs from the twin in ${differing(shown, twin).to_str()} pixels",
		if (differ <= c.allowed) "" else "picture differs from the reference in ${differ.to_str()} pixels",
		if (state.frames == passes and passes > 0) "" else "${state.frames.to_str()} frames for ${passes.to_str()} passes",
		if (distinct(reference) > 2) "" else "the reference picture has no detail",
	].keep_if(|p| !p.is_empty())
	verdict = if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"
	"${c.name}: ${verdict} (${passes.to_str()} passes, ${state.dispatches.to_str()} dispatches, ${differ.to_str()} of ${(c.width * c.height).to_str()} pixels differ from the reference)\n"
}

too_large! : () => Str
too_large! = || {
	(gpu, surface) = Fake.start!(1, 1)
	view = view_of({ name: "", width: 1, height: 1, re: 0.0, im: 0.0, step: 0.01, limit: 1, method: Auto, coarse: 1, chunk: 1, allowed: 0, reference: Double })
	result = Render.render!(gpu, { surface, width: 4096, height: 2048 }, view, [], Render.options)
	match result {
		Err(Invalid(_)) => "too large: ok\n"
		_ => "too large: FAIL not Invalid\n"
	}
}

# The twin kernel over the whole grid, run until every pixel is done, then coloured.
twin_picture : Case, Orbit.View, List(U8), Bool -> List(U8)
twin_picture = |c, view, orbit, perturb| {
	count = (c.width * c.height).to_u64()
	stride = if (perturb) 6 else 4
	var $state = List.repeat(0, count * stride * 4)
	params =
		if perturb {
			Cpu.perturb_params_bytes({ chunk: c.limit, height: c.height, limit: c.limit, orbit_len: (orbit.len() // 12).to_u32_wrap(), step_e: view.scale.e, step_m: view.scale.m, width: c.width })
		} else {
			Cpu.direct_params_bytes({ chunk: c.limit, ci: c.im.to_f32_wrap(), cr: c.re.to_f32_wrap(), height: c.height, limit: c.limit, step: c.step.to_f32_wrap(), width: c.width })
		}
	$state = if (perturb) Cpu.perturb(orbit, params, $state, count) else Cpu.direct(params, $state, count)
	colour = Cpu.colour_params_bytes({ grid_width: c.width, limit: c.limit, n_word: if (perturb) 5 else 1, scale: 1, stride: stride.to_u32_wrap(), width: c.width })
	Cpu.colour(colour, $state, count)
}

# The escape counts of a direct iteration, coloured as the kernels colour.
reference_picture : Case -> List(U8)
reference_picture = |c| {
	var $words = []
	for y in 0.U32..<c.height {
		for x in 0.U32..<c.width {
			dr = (x.to_f64() - c.width.to_f64() * 0.5 + 0.5) * c.step
			di = (c.height.to_f64() * 0.5 - y.to_f64() - 0.5) * c.step
			n = match c.reference {
				Double => count_double(c.re + dr, c.im + di, c.limit)
				Big => count_big(number(c.re).add(number(dr)), number(c.im).add(number(di)), c.limit)
			}
			$words = $words.concat([1, n, 0, 0])
		}
	}
	colour = Cpu.colour_params_bytes({ grid_width: c.width, limit: c.limit, n_word: 1, scale: 1, stride: 4, width: c.width })
	Cpu.colour(colour, Cpu.word_bytes($words), (c.width * c.height).to_u64())
}

count_double : F64, F64, U32 -> U32
count_double = |cr, ci, limit| {
	var $zr = 0.0.F64
	var $zi = 0.0.F64
	var $n = 0.U32
	while $n < limit {
		r = $zr * $zr - $zi * $zi + cr
		$zi = 2.0 * $zr * $zi + ci
		$zr = r
		$n = $n + 1
		if $zr * $zr + $zi * $zi > 4.0 {
			break
		}
	}
	$n
}

count_big : BigFloat, BigFloat, U32 -> U32
count_big = |cr, ci, limit| {
	four = number(4.0)
	var $zr = BigFloat.zero(5)
	var $zi = BigFloat.zero(5)
	var $n = 0.U32
	while $n < limit {
		r = $zr.square().sub($zi.square()).add(cr)
		cross = $zr.mul($zi)
		$zi = cross.add(cross).add(ci)
		$zr = r
		$n = $n + 1
		if $zr.square().add($zi.square()).compare(four) == Greater {
			break
		}
	}
	$n
}

# The pixels (4 bytes) that differ.
differing : List(U8), List(U8) -> U64
differing = |a, b| {
	var $count = if (a.len() == b.len()) 0 else a.len().max(b.len()) // 4
	if a.len() == b.len() {
		for i in 0.U64..<(a.len() // 4) {
			if a.sublist({ start: i * 4, len: 4 }) != b.sublist({ start: i * 4, len: 4 }) {
				$count = $count + 1
			}
		}
	}
	$count
}

# The number of different pixel colours.
distinct : List(U8) -> U64
distinct = |a| {
	words = Cpu.words_of(a)
	var $seen = []
	for w in words {
		if !$seen.contains(w) {
			$seen = $seen.append(w)
		}
	}
	$seen.len()
}
