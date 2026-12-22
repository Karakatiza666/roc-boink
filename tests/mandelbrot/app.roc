# `mandelbrot.Render.render!` on the CPU fake GPU (scripts/gpu-packages-test.sh): the picture
# of each view against the twin kernel run to the end, and against a direct iteration in F64
# or BigFloat (an implementation that shares no code with the kernels). With a table, the
# bilinear approximation table is built by a `core.Worker` job (run here as `roc_job` runs
# it), and the picture is also compared with the one without the table.
app [run!] {
	bigfloat: "../../packages/bigfloat/main.roc",
	core: "../../packages/core/main.roc",
	floatexp: "../../packages/floatexp/main.roc",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "platform/main.roc",
}

import pf.Host
import bigfloat.BigFloat
import core.Codec
import core.Worker
import floatexp.FloatExp
import mandelbrot.Bla
import mandelbrot.Cpu
import mandelbrot.Math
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
	# With a table: the pixels that may differ from the picture without it; the render must
	# take fewer passes.
	bla : [NoTable, Table(U64)],
}

cases : List(Case)
cases = [
	{ name: "direct", width: 48, height: 32, re: -0.5, im: 0.0, step: 0.06, limit: 200, method: Auto, coarse: 4, chunk: 37, allowed: 8, reference: Double, bla: NoTable },
	{ name: "perturb shallow", width: 48, height: 32, re: -0.75, im: 0.1, step: 0.004, limit: 300, method: Perturb, coarse: 2, chunk: 64, allowed: 6, reference: Double, bla: NoTable },
	{ name: "perturb wide", width: 48, height: 32, re: -0.5, im: 0.0, step: 0.06, limit: 200, method: Perturb, coarse: 1, chunk: 200, allowed: 6, reference: Double, bla: NoTable },
	{ name: "perturb escaping center", width: 32, height: 24, re: 0.3, im: 0.55, step: 0.01, limit: 300, method: Perturb, coarse: 1, chunk: 300, allowed: 14, reference: Double, bla: NoTable },
	{ name: "perturb deep", width: 8, height: 6, re: 0.0, im: 1.0, step: 1.0e-50, limit: 300, method: Auto, coarse: 1, chunk: 50, allowed: 0, reference: Big, bla: NoTable },
	{ name: "bla deep", width: 8, height: 6, re: 0.0, im: 1.0, step: 1.0e-50, limit: 300, method: Auto, coarse: 1, chunk: 5, allowed: 0, reference: Big, bla: Table(0) },
	{ name: "bla 1e-12", width: 48, height: 32, re: 0.0, im: 1.0, step: 1.0e-12, limit: 300, method: Perturb, coarse: 2, chunk: 5, allowed: 0, reference: Double, bla: Table(0) },
	{ name: "bla elephant", width: 48, height: 32, re: 0.001643721971153, im: -0.822467633298876, step: 1.0e-11, limit: 3000, method: Perturb, coarse: 4, chunk: 5, allowed: 18, reference: Double, bla: Table(14) },
	{ name: "bla seahorse", width: 48, height: 32, re: -0.743643887037151, im: 0.13182590420533, step: 1.0e-11, limit: 3000, method: Perturb, coarse: 1, chunk: 5, allowed: 115, reference: Double, bla: Table(100) },
]

run! : () => Str
run! = || {
	Host.cell_put!(0, Box.box(Fake.empty))
	var $report = []
	for c in cases {
		$report = $report.append(check!(c))
	}
	$report = $report.append(too_large!())
	$report = $report.append(four_k!())
	Str.join_with($report, "")
}

bla_job : Worker.Job(List(U8), List(U8))
bla_job = Worker.job("bla", Codec.bytes("application/octet-stream"), Codec.bytes("application/octet-stream"), Bla.job)

# The table of an orbit, as the worker answers: 1 and the output of the job.
table! : Case, Orbit.View, List(U8) => List(U8)
table! = |c, view, orbit| {
	dc = Bla.radius(view.scale, c.width, c.height, c.coarse)
	answer = Worker.run_message([Worker.entry(bla_job)], "bla\u(0)".to_utf8().concat(Bla.input(orbit, dc)))
	if (answer.first() == Ok(1)) answer.drop_first(1) else []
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
	table = match c.bla {
		NoTable => []
		Table(_) => table!(c, view, orbit)
	}
	(plain_shown, plain_passes) = match c.bla {
		NoTable => ([], 0)
		Table(_) => {
			(plain_gpu, plain_surface) = Fake.start!(c.width, c.height)
			plain = Render.render!(plain_gpu, { surface: plain_surface, width: c.width, height: c.height }, view, orbit, { chunk: c.chunk, coarse: c.coarse, method: c.method, offset: { x: 0, y: 0 }, table: [] })
			shown = Fake.state!({}).surfaces.get(0) ?? []
			(
				shown,
				match plain {
					Ok(done) => done.passes
					Err(_) => 0
				},
			)
		}
	}
	(gpu, surface) = Fake.start!(c.width, c.height)
	result = Render.render!(gpu, { surface, width: c.width, height: c.height }, view, orbit, { chunk: c.chunk, coarse: c.coarse, method: c.method, offset: { x: 0, y: 0 }, table })
	state = Fake.state!({})
	passes = match result {
		Ok(done) => done.passes
		Err(_) => 0
	}
	shown = state.surfaces.get(0) ?? []
	twin = twin_picture(c, view, orbit, perturb, table)
	from_plain = match c.bla {
		NoTable => 0
		Table(_) => differing(shown, plain_shown)
	}
	table_problem = match c.bla {
		NoTable => ""
		Table(bound) =>
			if table.is_empty() {
				"the job built no table"
			} else if from_plain > bound {
				"picture differs from the one without a table in ${from_plain.to_str()} pixels"
			} else if passes >= plain_passes {
				"${passes.to_str()} passes, ${plain_passes.to_str()} without the table"
			} else {
				""
			}
	}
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
		table_problem,
	].keep_if(|p| !p.is_empty())
	verdict = if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"
	without = match c.bla {
		NoTable => ""
		Table(_) => "; without the table ${plain_passes.to_str()} passes, ${from_plain.to_str()} pixels differ between the two, ${differing(plain_shown, reference).to_str()} from the reference"
	}
	"${c.name}: ${verdict} (${passes.to_str()} passes, ${state.dispatches.to_str()} dispatches, ${differ.to_str()} of ${(c.width * c.height).to_str()} pixels differ from the reference${without})\n"
}

too_large! : () => Str
too_large! = || {
	(gpu, surface) = Fake.start!(1, 1)
	view = view_of({ name: "", width: 1, height: 1, re: 0.0, im: 0.0, step: 0.01, limit: 1, method: Auto, coarse: 1, chunk: 1, allowed: 0, reference: Double, bla: NoTable })
	result = Render.render!(gpu, { surface, width: 16384, height: 16384 }, view, [], Render.options)
	match result {
		Err(Invalid(_)) => "too large: ok\n"
		_ => "too large: FAIL not Invalid\n"
	}
}

# The state of a pixel before the first pass.
Fresh := { tag : {} }.{
	at : Fresh, U32 -> Math.DirectState
	at = |_, _| { done: 0, n: 0, zi: 0, zr: 0 }
}

# A 4K surface, more pixels than one dispatch of 65535 workgroups: every pixel is drawn, and
# pixels past that count have the colour of the twin kernel at their index.
four_k! : () => Str
four_k! = || {
	width = 3840.U32
	height = 2160.U32
	view = view_of({ name: "", width, height, re: -0.5, im: 0.0, step: 0.0008, limit: 3, method: Direct, coarse: 4, chunk: 3, allowed: 0, reference: Double, bla: NoTable })
	(gpu, surface) = Fake.start!(width, height)
	result = Render.render!(gpu, { surface, width, height }, view, [], { chunk: 3, coarse: 4, method: Direct, offset: { x: 0, y: 0 }, table: [] })
	shown = Fake.state!({}).surfaces.get(0) ?? []
	params = { chunk: 3, ci: 0, cr: -0.5, height, limit: 3, step: 0.0008, width }
	colour = { grid_width: width, limit: 3, n_word: 1, scale: 1, stride: 4, width }
	var $wrong = 0.U64
	for index in [0, 4194239, 4194240, 6000000, 8294399, 7000123, 5000001] {
		pixel = index.to_u32_wrap()
		s = Math.direct(pixel, { params: Cpu.Buf.from_list([params]), state: Fresh.({ tag: {} }) })
		words = [s.done, s.n, 0, 0]
		# The colour kernel for a grid of one pixel.
		want = Cpu.colour(Cpu.colour_params_bytes({ ..colour, grid_width: 1, width: 1 }), Cpu.word_bytes(words), 1).take_first(4)
		if shown.sublist({ start: index * 4, len: 4 }) != want {
			$wrong = $wrong + 1
		}
	}
	if result.is_ok() and shown.len() == 3840 * 2160 * 4 and $wrong == 0 {
		"4K surface: ok\n"
	} else {
		"4K surface: FAIL ${$wrong.to_str()} of 7 pixels wrong\n"
	}
}

# The twin kernel over the whole grid, run until every pixel is done, then coloured.
twin_picture : Case, Orbit.View, List(U8), Bool, List(U8) -> List(U8)
twin_picture = |c, view, orbit, perturb, table| {
	count = (c.width * c.height).to_u64()
	stride = if (perturb) 6 else 4
	var $state = List.repeat(0, count * stride * 4)
	params =
		if perturb {
			Cpu.perturb_params_bytes({ bla: if (table.is_empty()) 0 else Bla.starts(orbit.len() // 12).to_u32_wrap(), chunk: c.limit, height: c.height, limit: c.limit, off_x: 0, off_y: 0, orbit_len: (orbit.len() // 12).to_u32_wrap(), step_e: view.scale.e, step_m: view.scale.m, width: c.width })
		} else {
			Cpu.direct_params_bytes({ chunk: c.limit, ci: c.im.to_f32_wrap(), cr: c.re.to_f32_wrap(), height: c.height, limit: c.limit, step: c.step.to_f32_wrap(), width: c.width })
		}
	$state = if (perturb) Cpu.perturb(orbit, params, $state, table, count) else Cpu.direct(params, $state, count)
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
