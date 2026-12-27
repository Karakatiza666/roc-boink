# `mandelbrot.Render.render!` on the CPU fake GPU (scripts/gpu-packages-test.sh): the picture
# of each view against the twin kernel run to the end, and its smooth counts against a direct
# iteration in F64 or BigFloat (an implementation that shares no code with the kernels). With a table, the
# bilinear approximation table is built by a `core.Worker` job (run here as `roc_job` runs
# it), and the picture is also compared with the one without the table.
app [run!] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.1/8pNJi8Y5LVPb2xhzW3pax5EVSuKXzYfCHZqpDSMTfoUw.tar.zst",
	core: "../../packages/core/main.roc",
	floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.0/8yVNMuuoj3VSNyNDjXiH52wUxgRGJL7BxSQFZeLo1pcE.tar.zst",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "platform/main.roc",
}

import pf.Host
import bigfloat.BigFloat
import core.Codec
import core.Encoder
import core.GpuDevice
import core.Worker
import floatexp.FloatExp
import mandelbrot.Bla
import mandelbrot.Camera
import mandelbrot.Check
import mandelbrot.Cpu
import mandelbrot.Math
import mandelbrot.Orbit
import mandelbrot.Paint
import mandelbrot.Render
import mandelbrot.Rest
import mandelbrot.Sampler
import mandelbrot.Samples
import mandelbrot.Series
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
	# Pixels whose smooth count may differ from the reference (by `near` or more, or inside in
	# one only).
	allowed : U64,
	# `Steady(n)`: as `Double`, but `allowed` and `Table` count the steady pixels only (`steady_of`), of
	# which there must be `n` at least. For a view where many pixels hang on the last bits.
	reference : [Double, Big, Steady(U64)],
	# With a table: the pixels whose smooth count may differ so from the twin without it; the render must
	# take fewer passes.
	bla : [NoTable, Table(U64)],
}

cases : List(Case)
cases = [
	{ name: "direct", width: 48, height: 32, re: -0.5, im: 0.0, step: 0.06, limit: 200, method: Auto, coarse: 4, chunk: 37, allowed: 8, reference: Double, bla: NoTable },
	{ name: "perturb shallow", width: 48, height: 32, re: -0.75, im: 0.1, step: 0.004, limit: 300, method: Perturb, coarse: 2, chunk: 64, allowed: 8, reference: Double, bla: NoTable },
	{ name: "perturb wide", width: 48, height: 32, re: -0.5, im: 0.0, step: 0.06, limit: 200, method: Perturb, coarse: 1, chunk: 200, allowed: 6, reference: Double, bla: NoTable },
	{ name: "perturb escaping center", width: 32, height: 24, re: 0.3, im: 0.55, step: 0.01, limit: 300, method: Perturb, coarse: 1, chunk: 300, allowed: 14, reference: Double, bla: NoTable },
	{ name: "perturb deep", width: 8, height: 6, re: 0.0, im: 1.0, step: 1.0e-50, limit: 300, method: Auto, coarse: 1, chunk: 50, allowed: 0, reference: Big, bla: NoTable },
	{ name: "bla deep", width: 8, height: 6, re: 0.0, im: 1.0, step: 1.0e-50, limit: 300, method: Auto, coarse: 1, chunk: 5, allowed: 0, reference: Big, bla: Table(0) },
	{ name: "bla 1e-12", width: 48, height: 32, re: 0.0, im: 1.0, step: 1.0e-12, limit: 300, method: Perturb, coarse: 2, chunk: 5, allowed: 1, reference: Double, bla: Table(0) },
	{ name: "bla elephant", width: 48, height: 32, re: 0.001643721971153, im: -0.822467633298876, step: 1.0e-11, limit: 3000, method: Perturb, coarse: 4, chunk: 5, allowed: 23, reference: Double, bla: Table(20) },
	{ name: "bla seahorse", width: 48, height: 32, re: -0.743643887037151, im: 0.13182590420533, step: 1.0e-11, limit: 3000, method: Perturb, coarse: 1, chunk: 5, allowed: 0, reference: Steady(870), bla: Table(0) },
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
	$report = $report.append(sampled!({ ..still, name: "samples, F32" })).append(sampled!({ ..near, name: "samples, perturbation" }))
	$report = $report.append(paced!()).append(levelled!()).append(widened!()).append(started!("spiral", spiral.re, spiral.im)).append(started!("seahorse", near.re, near.im))
	$report = $report.append(checked!("table", -90)).append(checked!("table", -342)).append(checked!("series", -46)).append(checked!("series", -58))
	for m in moves {
		$report = $report.append(moved!(m))
	}
	for v in interiors {
		$report = $report.append(proven!(v))
	}
	for r in rests {
		$report = $report.append(rested!(r))
	}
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
	plain_passes = match c.bla {
		NoTable => 0
		Table(_) => {
			(plain_gpu, plain_surface) = Fake.start!(c.width, c.height)
			plain = Render.render!(plain_gpu, { surface: plain_surface, width: c.width, height: c.height }, view, orbit, { chunk: c.chunk, coarse: c.coarse, look: Full, method: c.method, offset: { x: 0, y: 0 }, series: [], table: [] })
			match plain {
				Ok(done) => done.passes
				Err(_) => 0
			}
		}
	}
	(gpu, surface) = Fake.start!(c.width, c.height)
	result = Render.render!(gpu, { surface, width: c.width, height: c.height }, view, orbit, { chunk: c.chunk, coarse: c.coarse, look: Full, method: c.method, offset: { x: 0, y: 0 }, series: [], table })
	state = Fake.state!({})
	passes = match result {
		Ok(done) => done.passes
		Err(_) => 0
	}
	shown = Fake.surface(state, 0)
	states = twin_states(c, view, orbit, perturb, table)
	twin = Cpu.picture({ full: Bool.True, height: c.height, limit: c.limit, perturb, width: c.width }, states)
	reference = reference_words(c)
	steady = match c.reference {
		Steady(_) => steady_of(c, reference)
		_ => reference.map(|_| Bool.True)
	}
	(counted, least) = (
		steady.keep_if(|x| x).len(),
		match c.reference {
			Steady(n) => n
			_ => 0
		},
	)
	from_plain = match c.bla {
		NoTable => 0
		Table(_) => apart(where_true(outcomes(states, perturb), steady), where_true(outcomes(twin_states(c, view, orbit, perturb, []), perturb), steady))
	}
	table_problem = match c.bla {
		NoTable => ""
		Table(bound) =>
			if table.is_empty() {
				"the job built no table"
			} else if from_plain > bound {
				"the counts differ from those without a table in ${from_plain.to_str()} pixels"
			} else if passes >= plain_passes {
				"${passes.to_str()} passes, ${plain_passes.to_str()} without the table"
			} else {
				""
			}
	}
	differ = apart(where_true(outcomes(states, perturb), steady), where_true(reference, steady))
	kind = if (perturb) "perturb" else "direct"
	problems = [
		if (result.is_ok()) "" else "render! failed",
		if (state.log.contains(kind)) "" else "not the ${kind} kernel",
		if (shown == twin) "" else "picture differs from the twin in ${differing(shown, twin).to_str()} pixels",
		if (differ <= c.allowed) "" else "picture differs from the reference in ${differ.to_str()} pixels",
		if (counted >= least) "" else "only ${counted.to_str()} pixels are steady",
		if (state.frames == passes and passes > 0) "" else "${state.frames.to_str()} frames for ${passes.to_str()} passes",
		if (distinct(Cpu.word_bytes(reference)) > 2) "" else "the reference picture has no detail",
		if (banded!(c, view, orbit, perturb, table) == Ok(outcomes(states, perturb))) "" else "the bands give other words than the passes",
		table_problem,
	].keep_if(|p| !p.is_empty())
	verdict = if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"
	without = match c.bla {
		NoTable => ""
		Table(_) => "; without the table ${plain_passes.to_str()} passes, ${from_plain.to_str()} pixels differ between the two"
	}
	"${c.name}: ${verdict} (${passes.to_str()} passes, ${state.dispatches.to_str()} dispatches, ${differ.to_str()} of ${counted.to_str()}${if (least > 0) " steady" else ""} pixels differ from the reference${without})\n"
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

# Passes by the clock (here one that goes on 100 ms a dispatch, so the passes get shorter): fewer
# presents than passes, and the same picture. And a render whose first pass ends every pixel, before
# the limit and before a present is due: that end is counted and presented. And one that a count ends after
# a later pass, before the limit: the time of that pass counts too.
paced! : () => Str
paced! = || {
	c = { name: "", width: 240, height: 160, re: -0.743643887037151, im: 0.13182590420533, step: 1.0e-11, limit: 3000, method: Perturb, coarse: 1, chunk: 5, allowed: 0, reference: Double, bla: NoTable }
	view = view_of(c)
	orbit = Orbit.reference(view)
	table = Bla.table(orbit, Bla.radius(view.scale, c.width, c.height, 4))
	draw! = |block, pace| {
		(gpu, surface) = Fake.start!(c.width, c.height)
		room = Render.room!(gpu, App, c.width * c.height)?
		start = { anchor: { im: view.center_im, re: view.center_re }, block, height: c.height, kind: Perturb, offset: { x: 0, y: 0 }, points: Orbit.count(orbit), room, view, width: c.width }
		done = Render.refine!(gpu, { surface, width: c.width, height: c.height }, start, { look: Full, orbit, pace, plain: Orbit.plain(orbit), series: [], table }, |_, _| {})?
		Ok((done.times, Fake.state!({})))
	}
	now! = || Fake.state!({}).dispatches * 100
	at_once = match (draw!(1, Fixed(3000)), draw!(1, Paced({ ms: 40, now!: || 0, show: 1000, turns: 2900 * c.width * c.height * 3 }))) {
		(Ok((_, fixed)), Ok((once, state))) => {
			fine = Fake.surfaces(state) == Fake.surfaces(fixed) and once.passes == 1 and once.chunk < 3000 and once.left == 0 and state.frames == 1
			"at once: ${if (fine) "ok" else "FAIL"} (${once.passes.to_str()} passes of ${once.chunk.to_str()} turns, ${state.frames.to_str()} presents)\n"
		}
		_ => "at once: FAIL not drawn\n"
	}
	paced = match (draw!(4, Fixed(3000)), draw!(4, Paced({ ms: 40, now!, show: 700, turns: 0 }))) {
		(Ok((times, fixed)), Ok((quick, state))) => {
			fine = Fake.surfaces(state) == Fake.surfaces(fixed) and quick.passes > times.passes and state.frames < quick.passes and quick.step == quick.passes * 100
			"paced: ${if (fine) "ok" else "FAIL"} (${quick.passes.to_str()} passes, ${state.frames.to_str()} presents; ${times.passes.to_str()} passes of 3000 turns)\n"
		}
		_ => "paced: FAIL not drawn\n"
	}
	# Large enough for a first pass of 1562 turns (`Render.first_chunk`).
	wide = { ..c, width: 480, height: 320, limit: 20000 }
	far = view_of(wide)
	long = Orbit.reference(far)
	ended! = |pace| {
		(gpu, surface) = Fake.start!(wide.width, wide.height)
		room = Render.room!(gpu, App, wide.width * wide.height)?
		start = { anchor: { im: far.center_im, re: far.center_re }, block: 1, height: wide.height, kind: Perturb, offset: { x: 0, y: 0 }, points: Orbit.count(long), room, view: far, width: wide.width }
		done = Render.refine!(gpu, { surface, width: wide.width, height: wide.height }, start, { look: Full, orbit: long, pace, plain: Orbit.plain(long), series: [], table: [] }, |_, _| {})?
		Ok((done.times, Fake.state!({})))
	}
	counted = match (ended!(Fixed(20001)), ended!(Paced({ ms: 100, now!, show: 100, turns: 0 }))) {
		(Ok((_, fixed)), Ok((times, state))) => {
			fine = Fake.surfaces(state) == Fake.surfaces(fixed) and times.passes > 1 and times.passes * times.chunk.to_u64() <= far.limit.to_u64() and times.left == 0 and times.step == times.passes * 100
			"counted: ${if (fine) "ok" else "FAIL"} (${times.passes.to_str()} passes of ${times.chunk.to_str()} turns in ${times.step.to_str()} ms, ${times.left.to_str()} pixels left)\n"
		}
		_ => "counted: FAIL not drawn\n"
	}
	"${paced}${at_once}${counted}"
}

# One state for every index: `Math.perturb` on a single pixel.
One := { state : Math.PerturbState }.{
	at : One, U32 -> Math.PerturbState
	at = |One.(o), _| o.state
}

# Where the table of a request (`2^20` wider than the view here) takes at most 1.1 times the turns
# of one 4 times as wide as the view: a spiral, and the Feigenbaum point, where a table wider
# than the view at a pixel of `2^-58` skips far less. A turn is one `perturb` of `chunk` 1.
widened! : () => Str
widened! = || {
	places = [
		("spiral 2^-142", "-0.77661059259970185656403950255299474932817032143986600096924365785204686090459870878696142803205041429132937443851811918717", "0.134608961675028166056737270233057809541187496220403617339979232755439969261824346863746737537208675713465421561764115586677", -142),
		("Feigenbaum 2^-100", "-1.40115518909205060052", "0", -100),
	]
	Str.join_with(places.map(|(name, re, im, depth)| turns_of(name, re, im, depth)), "")
}

turns_of : Str, Str, Str, I32 -> Str
turns_of = |name, re, im, depth| {
	pixel = { m: 1, e: depth }
	big = |t| BigFloat.from_str(t, 5) ?? BigFloat.zero(5)
	view = {
		re: big(re),
		im: big(im),
		span: pixel.times(FloatExp.from_f64(1080)),
	}
	request = Camera.request(view, 1920, 1080, Bool.True, None)
	wide = Camera.orbit_job(request)
	fitted = Bla.table(wide.orbit, Camera.reach(Camera.step(view, 1080), 1920, 1080, { x: 0, y: 0 }).times_pow2(2))
	limit = Camera.limit(pixel)
	orbit = Cpu.Buf.from_list(Cpu.orbit_points(wide.orbit))
	plain = Cpu.Buf.from_list(Cpu.plain_points(wide.plain))
	scale = pixel.times(FloatExp.from_f64(240))
	length = (wide.orbit.len() // 12).to_u32_wrap()
	params = Cpu.Buf.from_list([{ ..Cpu.perturb_view, bla: Bla.starts(length.to_u64()).to_u32_wrap(), block: 1, chunk: 1, height: 4, limit, off_x: 0, off_y: 0, orbit_len: length, step_e: scale.e, step_m: scale.m, width: 8 }])
	run = |bytes| {
		table = Cpu.Buf.from_list(Cpu.bla_entries(bytes))
		var $turns = 0.U64
		var $counts = []
		var $iterations = 0.U64
		for index in 0.U32..<32 {
			var $state = { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }
			while $state.done == 0 and $state.n < limit {
				$state = Math.perturb(index, { orbit, params, plain, state: One.({ state: $state }), table })
				$turns = $turns + 1
			}
			$counts = $counts.append($state.n)
			# `n` of a pixel that left the disk is its field word, in 1/65536.
			$iterations = $iterations + (if ($state.done == 1) $state.n.div_trunc_by(65536) else $state.n).to_u64()
		}
		{ counts: $counts, iterations: $iterations, turns: $turns }
	}
	(a, b) = (run(wide.table), run(fitted))
	differ = a.counts.fold_with_index(0.U64, |sum, n, i| if (b.counts.get(i) == Ok(n)) sum else sum + 1)
	iterations = a.iterations
	fine = !wide.table.is_empty() and wide.table != fitted and a.turns * 10 <= b.turns * 11 and a.turns * 2 < iterations and differ == 0
	"widened, ${name}: ${if (fine) "ok" else "FAIL"} (${(a.turns // 32).to_str()} turns a pixel, ${(b.turns // 32).to_str()} with the fitted table, ${(iterations // 32).to_str()} iterations; ${differ.to_str()} of 32 counts differ)\n"
}

# The self-check of a resting picture (`Check.run!`) of 256 by 4 pixels of a spiral, `2^depth`
# each (`Check` reads three rows): with its table (or series) it finds no bad pixel, with one that holds too long it says wrong.
# It leaves the picture as it was, also when a cancel stops it.
checked! : Str, I32 => Str
checked! = |skip, depth| {
	(width, height) = (256.U32, 4.U32)
	pixel : FloatExp
	pixel = { m: 1, e: depth }
	big = |t| BigFloat.from_str(t, 7) ?? BigFloat.zero(7)
	# 118 digits, for a pixel of `2^-342`, where the orbit has 13000 points near a cycle.
	view = {
		re: big("-0.77661059259970185656403950255299474932817032143986600096924365785204686090459870878696142803205041429132937443851811918717"),
		im: big("0.134608961675028166056737270233057809541187496220403617339979232755439969261824346863746737537208675713465421561764115586677"),
		span: pixel.times(FloatExp.from_f64(height.to_f64())),
	}
	deep = skip == "table"
	# The picture is where the edge of a view of 1920 by 1080 is, away from its reference.
	away = { x: 700.0.F32, y: 400.0.F32 }
	request = Camera.request(view, 1920, 1080, deep, None)
	reference = Camera.made(request, Camera.orbit_job(request))
	scale = Camera.step(view, height)
	points = Orbit.points({ center_im: view.im, center_re: view.re, limit: request.limit, scale: FloatExp.zero })
	sound = { orbit: reference.orbit, plain: reference.plain, series: if (deep) [] else reference.series, table: reference.table }
	# The radius of every step 2^20 times too large, or a series that drops 2^-8 of a step.
	broken =
		if deep {
			starts = Bla.starts(points.len())
			steps = Bla.steps(points, reference.radius).map(|x| { ..x, r: x.r.times_pow2(20) })
			{ ..sound, table: Bla.bytes(steps.drop_first(Bla.entries(starts) - Bla.stored(starts))) }
		} else {
			{ ..sound, series: Series.bytes(Series.entries_of(points, 3.90625e-3)) }
		}
	draw! = |bytes| {
		(gpu, surface) = Fake.start!(width, height)
		room = Render.room!(gpu, App, width * height)?
		picture = {
			anchor: { im: view.im, re: view.re },
			block: 1,
			height,
			kind: Perturb,
			offset: Camera.grid_offset(away, width, height),
			points: points.len(),
			room,
			view: { center_im: view.im, center_re: view.re, limit: Camera.limit(scale), scale },
			width,
		}
		done = (Render.refine!(gpu, { surface, width, height }, picture, { look: Plain, orbit: bytes.orbit, pace: Fixed(20000), plain: bytes.plain, series: bytes.series, table: bytes.table }, |_, _| {})?).picture
		tiles = Render.tiles!(gpu, App, width)?
		params = gpu.buffer!({ size: Render.step_params, usage: [Storage, CopyDst], owner: Task })?
		place! = |b| {
			Fake.put_bytes!(params, b)
			Ok(params)
		}
		tried! = || Check.run!(gpu, done, bytes, tiles, { ms: 8, now!: || (Fake.state!({})).dispatches * 3, turns: 100 }, place!)
		before = gpu.read!(done.room.now, 0, (width * height).to_u64() * 24)?
		tally = tried!()?
		Fake.cancel_after!(3)
		stopped = tried!()
		Fake.cancel_after!(1_000_000)
		after = gpu.read!(done.room.now, 0, (width * height).to_u64() * 24)?
		kept = before == after and stopped == Err(Canceled)
		Ok({ kept, skips: Check.skips(done, bytes), tally })
	}
	nothing = { ..sound, series: [], table: [] }
	match (draw!(sound), draw!(broken), draw!(nothing)) {
		(Ok(a), Ok(b), Ok(c)) => {
			problems = [
				if (broken != sound and a.skips and b.skips and !c.skips) "" else "nothing is skipped",
				if (a.tally.bad == 0 and a.tally.seen >= 400 and !Check.wrong(a.tally)) "" else "the sound ${skip} counts as wrong",
				if (c.tally == { bad: 0, seen: a.tally.seen }) "" else "a picture with nothing skipped differs from the check",
				if (Check.wrong(b.tally)) "" else "the broken ${skip} is not found",
				if (a.kept and b.kept and c.kept) "" else "the check or its cancel changes the picture",
			].keep_if(|t| !t.is_empty())
			"checked, ${skip} at 2^${depth.to_str()}: ${if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"} (${a.tally.bad.to_str()} of ${a.tally.seen.to_str()} steady pixels differ, ${b.tally.bad.to_str()} of ${b.tally.seen.to_str()} when broken)\n"
		}
		_ => "checked, ${skip}: FAIL not drawn\n"
	}
}

# The state of a pixel before the first pass.
Fresh := { tag : {} }.{
	at : Fresh, U32 -> Math.DirectState
	at = |_, _| { done: 0, n: 0, zi: 0, zr: 0 }
}

# A gesture as the explorer draws it, from layers alone: a picture dragged by 12 pixels, and a level
# 2 octaves out under it, drawn as a tile. The strip that the drag uncovers has the colours of the
# level, the rest is the old picture; the new picture starts with that. Then a level with the
# pixels of the new view, which gives a new picture all of its finished pixels.
levelled! : () => Str
levelled! = || {
	m = { ..near, name: "level" }
	(width, height) = (m.width, m.height)
	count = width * height
	draw! = || {
		(gpu, surface) = Fake.start!(width, height)
		target = { surface, width, height }
		first = camera_of(m)
		second = Camera.pan(first, height, 12, 0)
		reference = reference_of(m, first, width, height)
		opts = { look: Plain, orbit: reference.orbit, pace: Fixed(400), plain: reference.plain, series: [], table: [] }
		new! = |view, block| Ok(blank(m, view, reference, width, height, Render.room!(gpu, App, count)?, block))
		started = new!(first, 1)?
		drawn = (Render.refine!(gpu, target, started, opts, |_, _| {})?).picture
		shown = Fake.surface(Fake.state!({}), 0)
		slots = Render.slots!(gpu, App, count, 2)?
		flat = Render.flat!(gpu, drawn, slots.spare)?
		old = flat.picture

		# The part of the level that the new view sees is one tile.
		next = new!(second, 1)?
		level_view = { ..next.view, scale: next.view.scale.times_pow2(2) }
		rect = { height: 8.U32, width: 12.U32, x: 18.U32, y: 12.U32 }
		tiles = Render.tiles!(gpu, App, count)?
		part = Render.part_view(level_view, { height, width }, rect)
		center = { im: part.center_im, re: part.center_re, span: part.scale }
		tile = {
			..next,
			height: rect.height,
			offset: Camera.grid_offset(Camera.offset(reference, center, part.scale), rect.width, rect.height),
			room: { capacity: tiles.capacity, next: tiles.next, now: tiles.now, under: tiles.now },
			view: part,
			width: rect.width,
		}
		sources = Render.sources!(gpu, tile, { orbit: reference.orbit, plain: reference.plain, series: [], table: [] })?
		params = gpu.buffer!({ size: Render.step_params, usage: [Storage, CopyDst], owner: Task })?
		step! = |picture, turns_now, which| {
			Fake.put_bytes!(params, Render.step_bytes(picture, sources, turns_now, which))
			Render.piece!(gpu, picture, sources, params)
		}
		states! = |picture| gpu.read!(picture.room.now, 0, (rect.width * rect.height).to_u64() * 24)
		limit = part.limit
		# Two tiles of other places leave nothing in the buffers. Then one in pieces, as beside a
		# moving view, and one at once.
		other = { ..tile, offset: { x: tile.offset.x + 9, y: tile.offset.y - 5 } }
		once = step!(other, limit, First)?
		twice = step!({ ..other, room: once.room }, limit, First)?
		others = states!(twice)?
		piece = limit.div_trunc_by(3) + 1
		part1 = step!({ ..tile, room: twice.room }, piece, First)?
		part2 = step!(part1, piece, Next)?
		pieces = step!(part2, piece, Next)?
		by_pieces = states!(pieces)?
		whole = step!({ ..tile, room: pieces.room }, limit, First)?
		same = by_pieces == states!(whole)? and by_pieces != others

		level = Render.lay!(gpu, { layers: [], main: Some(whole) }, level_view, { height, width }, flat.spare)?
		# The words of the level: those of a picture of its whole grid in the tile, nothing outside.
		all = (Render.refine!(gpu, target, { ..new!(second, 1)?, offset: Camera.grid_offset(Camera.offset(reference, second, level_view.scale), width, height), view: level_view }, opts, |_, _| {})?).picture
		want = outcomes(gpu.read!(all.room.now, 0, count.to_u64() * 24)?, Bool.True)
		words = Cpu.words_of(gpu.read!(level.words, 0, count.to_u64() * 4)?)
		var $off = 0.U64
		for i in 0.U32..<count {
			(x, y) = (i.rem_by(width), i.div_trunc_by(width))
			inside = x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
			if words.get(i.to_u64()) != (if (inside) want.get(i.to_u64()) else Ok(0)) {
				$off = $off + 1
			}
		}

		show! = |scene| {
			bytes = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(scene, next.view, width, height, Plain))?
			Render.show!(gpu, target, scene, bytes)?
			Ok(Fake.surface(Fake.state!({}), 0))
		}
		seen = { layers: [Render.beneath(old), level], main: None }
		frame = show!(seen)?
		coarse = show!({ layers: [level], main: None })?
		moved = transformed(shown, m, Render.locate(old, next.view, width, height))
		var $wrong = 0.U64
		for y in 0.U64..<height.to_u64() {
			for x in 0.U64..<width.to_u64() {
				at = { start: (y * width.to_u64() + x) * 4, len: 4 }
				if frame.sublist(at) != (if (x < 12) coarse.sublist(at) else moved.sublist(at)) {
					$wrong = $wrong + 1
				}
			}
		}
		carried = Render.move!(gpu, old, seen, None, next, slots.all.get(0) ?? flat.spare)?
		start = show!(Render.alone(carried.picture))?

		# A level with the pixels of a new view, and a picture of nothing that takes them.
		done = (Render.refine!(gpu, target, carried.picture, opts, |_, _| {})?).picture
		final = Fake.surface(Fake.state!({}), 0)
		kept = Render.lay!(gpu, Render.alone(done), next.view, { height, width }, carried.spare)?
		# Some rows of it laid alone: they are those of the whole, and the other rows of the buffer stay.
		row = width.to_u64() * 4
		(from, rows) = (5.U32, 9.U32)
		some = gpu.buffer!({ size: count.to_u64() * 4, usage: [Storage, CopySrc, CopyDst], owner: Task })?
		Render.lay_rows!(gpu, Render.alone(done), next.view, { height, width }, { from, rows }, { into: some, out: slots.all.get(0) ?? flat.spare })?
		top = from.to_u64() * row
		middle = rows.to_u64() * row
		banded = gpu.read!(some, 0, count.to_u64() * 4)? == List.repeat(0, top).concat(gpu.read!(kept.words, top, middle)?).concat(List.repeat(0, count.to_u64() * 4 - top - middle))
		nothing = new!(first, 1)?
		again = Render.move!(gpu, nothing, { layers: [], main: None }, Some(kept), new!(second, 1)?, slots.all.get(1) ?? flat.spare)?
		given = Cpu.perturb_states(gpu.read!(again.picture.room.now, 0, count.to_u64() * 24)?).keep_if(|state| state.done == 0).len()
		# With a lower limit, what is inside there may leave the disk here.
		low = { ..kept, view: { ..kept.view, limit: kept.view.limit - 1 } }
		less = Render.move!(gpu, nothing, { layers: [], main: None }, Some(low), new!(second, 1)?, slots.all.get(1) ?? flat.spare)?
		open = Cpu.perturb_states(gpu.read!(less.picture.room.now, 0, count.to_u64() * 24)?)
		insides = outcomes(gpu.read!(done.room.now, 0, count.to_u64() * 24)?, Bool.True).keep_if(|word| word == Math.inside).len()
		_ = Render.refine!(gpu, target, again.picture, opts, |_, _| {})?
		from_level = Fake.surface(Fake.state!({}), 0)
		problems = [
			if (same) "" else "a tile in pieces is not the tile",
			if ($off == 0) "" else "${$off.to_str()} words of the level are wrong",
			if ($wrong == 0) "" else "${$wrong.to_str()} pixels of the frame are wrong",
			if (differing(start, frame) == 0) "" else "the new picture starts with ${differing(start, frame).to_str()} other pixels",
			if (distinct(coarse) > 2) "" else "the level has no detail",
			if (banded) "" else "rows that are laid alone are not those of the layer",
			if (given == 0) "" else "${given.to_str()} pixels go on that the level has",
			if (insides > 0 and open.keep_if(|state| state.done == 0).len() == insides) "" else "a level of a lower limit gives inside pixels",
			if (differing(from_level, final) == 0) "" else "the picture from the level differs in ${differing(from_level, final).to_str()} pixels",
		].keep_if(|text| !text.is_empty())
		Ok(problems)
	}
	match draw!() {
		Ok(problems) => "level: ${if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"}\n"
		Err(Canceled) => "level: FAIL canceled\n"
		Err(Invalid(e)) => "level: FAIL ${e}\n"
	}
}

# The samples of a picture at rest (`Sampler`): their mean is at most half as far from a picture with
# 4 by 4 pixels for each one as the picture alone is, a flat pixel keeps its colour, the picture stays
# as it is, also when a cancel stops the samples, and a slow GPU gets fewer. It gets none, and is told
# so, when every iteration runs in floatexp (`deep` with no table).
sampled! : Move => Str
sampled! = |m| {
	(width, height) = (m.width, m.height)
	count = width * height
	draw! = || {
		(gpu, surface) = Fake.start!(width, height)
		target = { surface, width, height }
		view = camera_of(m)
		reference = reference_of(m, view, width, height)
		opts = { look: Full, orbit: reference.orbit, pace: Fixed(400), plain: reference.plain, series: [], table: [] }
		drawn = (Render.refine!(gpu, target, blank(m, view, reference, width, height, Render.room!(gpu, App, count)?, 1), opts, |_, _| {})?).picture
		one = Fake.surface(Fake.state!({}), 0)
		states! = || gpu.read!(drawn.room.now, 0, count.to_u64() * 24)
		before = states!()?
		sources = Render.sources!(gpu, drawn, { orbit: reference.orbit, plain: reference.plain, series: [], table: [] })?
		tiles = Render.tiles!(gpu, App, Samples.tile_pixels(target))?
		sums = Sampler.sums!(gpu, App, Samples.strip_pixels(target))?
		params = gpu.buffer!({ size: Render.step_params, usage: [Storage, CopyDst], owner: Task })?
		place! = |bytes| {
			Fake.put_bytes!(params, bytes)
			Ok(params)
		}
		# A clock that goes on `ms` ms a dispatch. The progress goes into cell 1.
		samples! = |ms, use| {
			nothing : List(Sampler.Progress)
			nothing = []
			Host.cell_put!(1, Box.box(nothing))
			now! = || (Fake.state!({})).dispatches * ms
			done = Sampler.run!(
				gpu,
				target,
				drawn,
				use,
				{ sums, tiles },
				{ ms: 8, now!, turns: 40 },
				place!,
				|p| {
					told : List(Sampler.Progress)
					told = Box.unbox(Host.cell_take!(Host.Slot.Slot(1)))
					Host.cell_put!(1, Box.box(told.append(p)))
				},
			)
			told : List(Sampler.Progress)
			told = Box.unbox(Host.cell_take!(Host.Slot.Slot(1)))
			(done, told.map(|p| (p.shown, p.wanted)))
		}
		(slow, few) = samples!(15, sources)
		slow?
		bare = { ..sources, bla: 0, deep: Bool.True }
		(very_slow, two) = samples!(2000, sources)
		very_slow?
		(given_up, none) = samples!(2000, bare)
		given_up?
		(quick, all) = samples!(0, bare)
		quick?
		Fake.cancel_after!(90)
		(canceled, _) = samples!(0, sources)
		Fake.cancel_after!(1_000_000)
		frames = (Fake.state!({})).frames
		(done, progress) = samples!(0, sources)
		done?
		after = Fake.state!({})
		smooth = Fake.surface(after, 0)

		# Each pixel as 4 by 4, and the light of these with the slope over a pixel of the surface.
		(_, big) = Fake.start_more!(width * 4, height * 4)
		fine_view = { ..drawn, height: height * 4, offset: { x: drawn.offset.x * 4, y: drawn.offset.y * 4 }, room: Render.room!(gpu, App, count * 16)?, view: { ..drawn.view, scale: drawn.view.scale.times_pow2(-2) }, width: width * 4 }
		fine = (Render.refine!(gpu, { surface: big, width: width * 4, height: height * 4 }, fine_view, opts, |_, _| {})?).picture
		stride = if (drawn.kind == Perturb) 24 else 16
		counts = outcomes(gpu.read!(fine.room.now, 0, (count * 16).to_u64() * stride)?, drawn.kind == Perturb)
		want = oversampled(counts, width, height, drawn.view.limit)
		(near_it, far) = (distance(smooth, want), distance(one, want))

		# The flat pixels, found from the outcomes, and how far they moved.
		own = outcomes(before, drawn.kind == Perturb)
		still_ones = flat_pixels(own, width, height)
		moved_off = still_ones.keep_if(|i| !alike(one, smooth, i)).len()
		problems = [
			if (near_it * 2 < far) "" else "the mean is ${near_it.to_str()} off, the picture ${far.to_str()}",
			if (!still_ones.is_empty() and moved_off == 0) "" else "${moved_off.to_str()} of ${still_ones.len().to_str()} flat pixels changed",
			if (states!()? == before) "" else "the picture changed",
			if (canceled == Err(Canceled)) "" else "not canceled",
			if (progress == [(2, 16), (4, 16), (8, 16), (16, 16)] and after.frames == frames + 4) "" else "other presents",
			if (two == [(2, 2)] and none == [(1, 1)] and all.last() == Ok((16, 16))) "" else "a picture with no skips waits for a long sample",
			if (few.len() < 4 and few.last() == Ok((few.len().to_u32_wrap() * 2, few.len().to_u32_wrap() * 2))) "" else "a slow GPU gets as many samples",
		].keep_if(|text| !text.is_empty())
		Ok((problems, near_it, far, still_ones.len()))
	}
	match draw!() {
		Ok((problems, near_it, far, flat)) => "${m.name}: ${if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"} (${near_it.to_str()} from 4 by 4 pixels for one, ${far.to_str()} with one sample; ${flat.to_str()} of ${count.to_str()} pixels are flat)\n"
		Err(Canceled) => "${m.name}: FAIL canceled\n"
		Err(Invalid(e)) => "${m.name}: FAIL ${e}\n"
	}
}

# The colours of a picture from the outcomes of a grid with 4 by 4 pixels for each of its own: the
# mean of their light, with the slope from the pixels 4 away.
oversampled : List(U32), U32, U32, U32 -> List(U8)
oversampled = |counts, width, height, limit| {
	(across, down) = ((width * 4).to_i64(), (height * 4).to_i64())
	at = |x, y| if (x < 0 or y < 0 or x >= across or y >= down) 0 else counts.get((y * across + x).to_u64_wrap()) ?? 0
	byte = |x| (x.max(0).min(1) * 255 + 0.5).to_u32_wrap().to_u8_wrap()
	var $out = []
	for index in 0.U32..<(width * height) {
		(left, top) = (index.rem_by(width).to_i64() * 4, index.div_trunc_by(width).to_i64() * 4)
		var $sum = { b: 0.0.F32, g: 0.0.F32, r: 0.0.F32 }
		for k in 0.I64..<16 {
			(x, y) = (left + k.rem_by(4), top + k.div_trunc_by(4))
			word = at(x, y)
			if Math.escaped(word, limit) {
				rise = |u, v| {
					n = at(u, v)
					if (Math.escaped(n, limit)) Math.rise(word, n) else 0
				}
				(l, r, u, d) = (rise(x - 4, y), rise(x + 4, y), rise(x, y - 4), rise(x, y + 4))
				(sx, sy) = (l.abs().max(r.abs()), u.abs().max(d.abs()))
				c = Paint.light(word, { cx: (r - l) * 0.5, cy: (d - u) * 0.5, steep: (sx * sx + sy * sy).sqrt() })
				$sum = { b: $sum.b + c.b, g: $sum.g + c.g, r: $sum.r + c.r }
			}
		}
		c = Paint.screen({ b: $sum.b / 16, g: $sum.g / 16, r: $sum.r / 16 }, index)
		$out = $out.append(byte(c.r)).append(byte(c.g)).append(byte(c.b)).append(255)
	}
	$out
}

# The root of the mean square of the difference of two pictures, in 8-bit steps.
distance : List(U8), List(U8) -> F64
distance = |a, b| {
	sum = a.fold_with_index(
		0.0.F64,
		|total, x, i| {
			d = x.to_f64() - (b.get(i) ?? 0).to_f64()
			total + d * d
		},
	)
	(sum / a.len().max(1).to_f64()).sqrt()
}

# The pixels with 8 neighbours of about the same count: at most a quarter of an iteration off, or
# all in the set.
flat_pixels : List(U32), U32, U32 -> List(U64)
flat_pixels = |counts, width, height| {
	at = |x, y| counts.get((y * width + x).to_u64()) ?? 0
	var $out = []
	for y in 1.U32..<(height - 1) {
		for x in 1.U32..<(width - 1) {
			own = at(x, y)
			around = [at(x - 1, y - 1), at(x, y - 1), at(x + 1, y - 1), at(x - 1, y), at(x + 1, y), at(x - 1, y + 1), at(x, y + 1), at(x + 1, y + 1)]
			if around.all(|n| if (own == Math.inside or n == Math.inside) own == n else (n.to_i64() - own.to_i64()).abs() <= 16384) {
				$out = $out.append((y * width + x).to_u64())
			}
		}
	}
	$out
}

# Pixel `i` of the two pictures, within a step in each channel.
alike : List(U8), List(U8), U64 -> Bool
alike = |a, b, i| [0.U64, 1, 2].all(|c| ((a.get(i * 4 + c) ?? 0).to_i64() - (b.get(i * 4 + c) ?? 0).to_i64()).abs() <= 1)

# A 4K surface, more pixels than one dispatch of 65535 workgroups: every pixel is drawn, and
# pixels past that count have the colour of the twin kernel at their index.
four_k! : () => Str
four_k! = || {
	width = 3840.U32
	height = 2160.U32
	view = view_of({ name: "", width, height, re: -0.5, im: 0.0, step: 0.0008, limit: 3, method: Direct, coarse: 4, chunk: 3, allowed: 0, reference: Double, bla: NoTable })
	(gpu, surface) = Fake.start!(width, height)
	result = Render.render!(gpu, { surface, width, height }, view, [], { chunk: 3, coarse: 4, look: Full, method: Direct, offset: { x: 0, y: 0 }, series: [], table: [] })
	shown = Fake.surface(Fake.state!({}), 0)
	params = { block: 1, chunk: 3, ci: 0, cr: -0.5, fresh: 0, height, limit: 3, off_x: 0, off_y: 0, step: 0.0008, width }
	var $wrong = 0.U64
	for index in [0, 4194239, 4194240, 6000000, 8294399, 7000123, 5000001] {
		pixel = index.to_u32_wrap()
		s = Math.direct(pixel, { params: Cpu.Buf.from_list([params]), state: Fresh.({ tag: {} }) })
		words = [s.done, s.n, 0, 0]
		want = Cpu.picture({ full: Bool.True, height: 1, limit: 3, perturb: Bool.False, width: 1 }, Cpu.word_bytes(words))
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

# The twin kernel over the whole grid, run until every pixel is done: the states.
twin_states : Case, Orbit.View, List(U8), Bool, List(U8) -> List(U8)
twin_states = |c, view, orbit, perturb, table| {
	count = (c.width * c.height).to_u64()
	stride = if (perturb) 6 else 4
	var $state = List.repeat(0, count * stride * 4)
	params =
		if perturb {
			Cpu.perturb_params_bytes({ ..Cpu.perturb_view, bla: if (table.is_empty()) 0 else Bla.starts(orbit.len() // 12).to_u32_wrap(), block: 1, chunk: c.limit, height: c.height, limit: c.limit, off_x: 0, off_y: 0, orbit_len: (orbit.len() // 12).to_u32_wrap(), step_e: view.scale.e, step_m: view.scale.m, width: c.width })
		} else {
			Cpu.direct_params_bytes({ block: 1, chunk: c.limit, ci: c.im.to_f32_wrap(), cr: c.re.to_f32_wrap(), fresh: 0, height: c.height, limit: c.limit, off_x: 0, off_y: 0, step: c.step.to_f32_wrap(), width: c.width })
		}
	$state = if (perturb) Cpu.perturb(orbit, params, $state, table, count) else Cpu.direct(params, $state, count)
	$state
}

# The words of the grid from `Render.band_list`, in a buffer full of other words: two bands above the last one and then that, each in a
# list that is not waited for, as `Explorer.tile!` sends them. A dispatch past its band would write over the one before it.
banded! : Case, Orbit.View, List(U8), Bool, List(U8) => Try(List(U32), [Canceled, Invalid(Str)])
banded! = |c, view, orbit, perturb, table| {
	(gpu, _) = Fake.start!(c.width, c.height)
	count = c.width * c.height
	slots = Render.slots!(gpu, App, count, 0)?
	Fake.put_bytes!(slots.tile, List.repeat(7, count.to_u64() * 4))
	picture = {
		anchor: { im: view.center_im, re: view.center_re },
		block: 1,
		height: c.height,
		kind: if (perturb) Perturb else Direct,
		offset: { x: 0, y: 0 },
		points: Orbit.count(orbit),
		room: { capacity: slots.capacity, next: slots.tile, now: slots.tile, under: slots.tile },
		view,
		width: c.width,
	}
	sources = Render.sources!(gpu, picture, { orbit, plain: if (perturb) Orbit.plain(orbit) else [], series: [], table })?
	params = gpu.buffer!({ size: Render.step_params, usage: [Storage, CopyDst], owner: Task })?
	step = Render.band_rows(c.width).min(c.height)
	last = (c.height - 1) // step * step
	middle = last // step // 2 * step
	bands = [{ from: middle, rows: last - middle }, { from: 0, rows: middle }, { from: last, rows: c.height - last }].keep_if(|b| b.rows > 0)
	for band in bands {
		_ = gpu.send!(Render.band_list(Encoder.new({}), picture, sources, { params, words: slots.tile }, band), { ahead: 2 })?
	}
	Ok(Cpu.words_of(gpu.read!(slots.tile, 0, count.to_u64() * 4)?))
}

# What each pixel of states shows (`Math.outcome`).
outcomes : List(U8), Bool -> List(U32)
outcomes = |state, perturb|
	if perturb {
		Cpu.perturb_states(state).map(|s| Math.outcome(s.done, s.n))
	} else {
		Cpu.direct_states(state).map(|s| Math.outcome(s.done, s.n))
	}

# The pixels that are inside in one of the two only, or whose smooth counts are `near` or more
# apart.
apart : List(U32), List(U32) -> U64
apart = |a, b| {
	var $count = if (a.len() == b.len()) 0 else a.len().max(b.len())
	var $i = 0.U64
	for x in a {
		y = b.get($i) ?? 0
		$i = $i + 1
		gap = if (x > y) x - y else y - x
		if x != y and (x == Math.inside or y == Math.inside or gap >= near_count) {
			$count = $count + 1
		}
	}
	$count
}

# A tenth of an iteration.
near_count : U32
near_count = 6554

# The field words of a direct iteration: the smooth count `n + 4 - log2(log2 |z|^2)` of the
# first `|z|^2 > 256`, in 1/65536.
reference_words : Case -> List(U32)
reference_words = |c| {
	var $words = []
	for y in 0.U32..<c.height {
		for x in 0.U32..<c.width {
			dr = (x.to_f64() - c.width.to_f64() * 0.5 + 0.5) * c.step
			di = (c.height.to_f64() * 0.5 - y.to_f64() - 0.5) * c.step
			(n, size) = match c.reference {
				Double | Steady(_) => count_double(c.re + dr, c.im + di, c.limit)
				Big => count_big(number(c.re).plus(number(dr)), number(c.im).plus(number(di)), c.limit)
			}
			word =
				if size > 256.0 {
					smooth = n.to_f64() + 4.0 - log2(log2(size))
					(smooth * 65536.0 + 0.5).floor_to_i64_try().map_ok(|w| w.to_u32_wrap()) ?? 0
				} else {
					Math.inside
				}
			$words = $words.append(word)
		}
	}
	$words
}

# The steady pixels, as `Check.tally` has them: a move by either of `Check.moves`, about 1/256 of a pixel,
# keeps the count of `reference` within 1/16 of an iteration. The others differ between any two
# right computations.
steady_of : Case, List(U32) -> List(Bool)
steady_of = |c, reference| {
	moved = Check.moves.map(|by| reference_words({ ..c, re: c.re + by.x.to_f64() * c.step, im: c.im + by.y.to_f64() * c.step }))
	reference.map_with_index(|word, i| Check.tally({ moved: moved.map(|words| [words.get(i) ?? 0]), shown: [word], truth: [word] }).seen == 1)
}

# The items of `list` where `mask` is true.
where_true : List(U32), List(Bool) -> List(U32)
where_true = |list, mask| list.fold_with_index([], |out, x, i| if (mask.get(i) ?? Bool.False) out.append(x) else out)

# `log2` of `x >= 1`, by the bits of the result one after another.
log2 : F64 -> F64
log2 = |x| {
	var $m = x
	var $log = 0.0.F64
	while $m >= 2.0 {
		$m = $m / 2.0
		$log = $log + 1.0
	}
	var $bit = 0.5.F64
	for _ in 0.U32..<30 {
		$m = $m * $m
		if $m >= 2.0 {
			$m = $m / 2.0
			$log = $log + $bit
		}
		$bit = $bit / 2.0
	}
	$log
}

# The start of the series (`Series`) in `Render.render!`, at a pixel of `2^-46`: 24 by 13 pixels
# spread over a view of 1920 by 1080. The start takes at least a third of the iterations, the
# render fewer passes, and as many pixels are right (against a BigFloat iteration) as with every
# iteration run: `allowed` more may be wrong.
started! : Str, F64, F64 => Str
started! = |name, re, im| {
	c = { name, width: 24, height: 13, re, im, step: 80 * 1.4210854715202004e-14, limit: 2200, method: Perturb, coarse: 1, chunk: 50, allowed: 6, reference: Big, bla: NoTable }
	view = view_of(c)
	points = Orbit.points(view)
	orbit = Orbit.bytes(points)
	draw! = |series| {
		(gpu, surface) = Fake.start!(c.width, c.height)
		done = Render.render!(gpu, { surface, width: c.width, height: c.height }, view, orbit, { ..Render.options, chunk: c.chunk, coarse: c.coarse, method: c.method, series })?
		states = match done.state {
			[buffer] => gpu.read!(buffer, 0, (c.width * c.height).to_u64() * 24)?
			_ => []
		}
		Ok({ passes: done.passes, states })
	}
	list = Series.bytes(Series.entries(points))
	skip = Series.start(list, { limit: c.limit, reach: Camera.reach(view.scale, c.width, c.height, { x: 0, y: 0 }), step: view.scale }).skip
	match (draw!([]), draw!(list)) {
		(Ok(plain), Ok(quick)) => {
			want = reference_words(c)
			(a, b) = (apart(outcomes(plain.states, Bool.True), want), apart(outcomes(quick.states, Bool.True), want))
			mean = (turns(plain.states, Perturb, c.limit) // want.len()).to_u32_wrap()
			fine = skip * 3 >= mean and quick.passes + (skip // c.chunk).to_u64() <= plain.passes + 1 and b <= a + c.allowed
			"series, ${name}: ${if (fine) "ok" else "FAIL"} (starts at ${skip.to_str()} of ${mean.to_str()} iterations a pixel, ${quick.passes.to_str()} passes for ${plain.passes.to_str()}; ${b.to_str()} of ${want.len().to_str()} pixels are not the reference, ${a.to_str()} without it)\n"
		}
		_ => "series, ${name}: FAIL not drawn\n"
	}
}

# Views with much inside: the whole set, the neck at -0.75, the cusp of the cardioid, and the neck
# with a reference orbit (`Math.shallow`).
interiors : List(Case)
interiors = [
	inside_view("home", -0.5, 0.0, 0.06, Auto),
	inside_view("neck", -0.75, 0.0, 0.004, Direct),
	inside_view("cusp", 0.25, 0.0, 0.004, Direct),
	inside_view("neck, perturbation", -0.75, 0.0, 0.0001, Perturb),
]

inside_view : Str, F64, F64, F64, [Auto, Direct, Perturb] -> Case
inside_view = |name, re, im, step, method| { name, width: 48, height: 32, re, im, step, limit: 2000, method, coarse: 1, chunk: 2000, allowed: 0, reference: Double, bla: NoTable }

# The pixels that the kernel proves inside (`n` is `inside`) stay in the disk in F64 too, ten
# times as far.
proven! : Case => Str
proven! = |c| {
	view = view_of(c)
	perturb = c.method == Perturb
	states =
		if perturb {
			orbit = Orbit.reference(view)
			params = Cpu.perturb_params_bytes({ ..Cpu.perturb_view, bla: 0, block: 1, chunk: c.limit, height: c.height, limit: c.limit, off_x: 0, off_y: 0, orbit_len: (orbit.len() // 12).to_u32_wrap(), step_e: view.scale.e, step_m: view.scale.m, width: c.width })
			count = c.width.to_u64() * c.height.to_u64()
			Cpu.shallow(params, Orbit.plain(orbit), List.repeat(0, count * 24), count)
		} else {
			twin_states(c, view, [], Bool.False, [])
		}
	marked =
		if perturb {
			Cpu.perturb_states(states).map(|s| s.done == 2 and s.n == Math.inside)
		} else {
			Cpu.direct_states(states).map(|s| s.done == 2 and s.n == Math.inside)
		}
	var $proven = 0.U64
	var $wrong = 0.U64
	var $at = 0.U32
	for mark in marked {
		if mark {
			dr = (($at.rem_by(c.width)).to_f64() - c.width.to_f64() * 0.5 + 0.5) * c.step
			di = (c.height.to_f64() * 0.5 - ($at.div_trunc_by(c.width)).to_f64() - 0.5) * c.step
			(n, size) = count_double(c.re + dr, c.im + di, 20000)
			$proven = $proven + 1
			if n < 20000 or size > 256.0 {
				$wrong = $wrong + 1
			}
		}
		$at = $at + 1
	}
	inside = outcomes(states, perturb).keep_if(|w| w == Math.inside).len()
	fine = $wrong == 0 and $proven > 100
	"interior, ${c.name}: ${if (fine) "ok" else "FAIL"} (${$proven.to_str()} of ${inside.to_str()} inside pixels proven, ${$wrong.to_str()} of them leave in F64)\n"
}

# The limit at rest (`Rest.deepen!`), from `base`. `rounds`: the rounds there are.
Rested : { case : Case, base : U32, rounds : U32, allowed : U64 }

rests : List(Rested)
rests = [
	{ case: { ..inside_view("F32", -0.75, 0.1, 0.002, Direct), limit: 100 }, base: 100, rounds: 4, allowed: 0 },
	{ case: { ..inside_view("perturbation", -0.743643887037151, 0.13182590420533, 1.0e-6, Perturb), limit: 300 }, base: 300, rounds: 3, allowed: 0 },
	{ case: { ..inside_view("nothing to free", 0.6, 0.6, 0.002, Direct), limit: 100 }, base: 100, rounds: 0, allowed: 0 },
]

# The rounds give the picture that a draw with the limit that they reach gives, and free pixels
# that the limit of the depth left inside.
rested! : Rested => Str
rested! = |r| {
	c = r.case
	perturb = c.method == Perturb
	view = view_of(c)
	bytes_for = |limit| {
		orbit = if (perturb) Orbit.reference({ ..view, limit: limit + 500 }) else []
		{ orbit, plain: if (perturb) Orbit.plain(orbit) else [], series: [], table: [] }
	}
	(gpu, surface) = Fake.start!(c.width, c.height)
	target = { surface, width: c.width, height: c.height }
	draw! = || {
		first = bytes_for(c.limit)
		room = Render.room!(gpu, App, c.width * c.height)?
		spare = Render.slots!(gpu, App, c.width * c.height, 1)?.spare
		picture = { anchor: { im: view.center_im, re: view.center_re }, block: 1, height: c.height, kind: if (perturb) Perturb else Direct, offset: { x: 0, y: 0 }, points: Orbit.count(first.orbit), room, view, width: c.width }
		drawn = Render.refine!(gpu, target, picture, { look: Full, orbit: first.orbit, pace: Fixed(c.limit), plain: first.plain, series: [], table: [] }, |_, _| {})?
		shallow = Render.escaped!(gpu, drawn.picture)?
		done = Rest.deepen!(gpu, target, drawn.picture, spare, { base: r.base, look: Full, pace: Fixed(c.limit), times: drawn.times }, |limit| Ok(bytes_for(limit)), |_, _, _| {})?
		escaped = Render.escaped!(gpu, done.picture)?
		Ok({ limit: done.picture.view.limit, shallow, escaped, state: done.picture.room.now })
	}
	match draw!() {
		Ok(got) => {
			most = c.width.to_u64() * c.height.to_u64() * (if (perturb) 24 else 16)
			state = (Fake.state!({}).objects.get(got.state.id) ?? []).take_first(most)
			at = { ..c, limit: got.limit }
			last = bytes_for(got.limit)
			fresh = twin_states(at, view_of(at), last.orbit, perturb, [])
			(a, b) = (outcomes(state, perturb), outcomes(fresh, perturb))
			differ = apart(a, b)
			var $limit = c.limit
			for _ in 0.U32..<r.rounds {
				$limit = $limit * 2
			}
			freed = got.escaped.to_u64() - got.shallow.to_u64()
			fine = got.limit == $limit and differ <= r.allowed and (if (r.rounds == 0) freed == 0 else freed > 0) and got.escaped.to_u64() == b.keep_if(|w| w != 0 and w != Math.inside).len()
			"rested, ${c.name}: ${if (fine) "ok" else "FAIL"} (limit ${c.limit.to_str()} to ${got.limit.to_str()}, ${freed.to_str()} pixels freed, ${differ.to_str()} differ from a draw with that limit)\n"
		}
		Err(Canceled) => "rested, ${c.name}: FAIL canceled\n"
		Err(Invalid(e)) => "rested, ${c.name}: FAIL ${e}\n"
	}
}

count_double : F64, F64, U32 -> (U32, F64)
count_double = |cr, ci, limit| {
	var $zr = 0.0.F64
	var $zi = 0.0.F64
	var $n = 0.U32
	var $size = 0.0.F64
	while $n < limit {
		r = $zr * $zr - $zi * $zi + cr
		$zi = 2.0 * $zr * $zi + ci
		$zr = r
		$n = $n + 1
		$size = $zr * $zr + $zi * $zi
		if $size > 256.0 {
			break
		}
	}
	($n, $size)
}

count_big : BigFloat, BigFloat, U32 -> (U32, F64)
count_big = |cr, ci, limit| {
	bound = number(256.0)
	var $zr = BigFloat.zero(5)
	var $zi = BigFloat.zero(5)
	var $n = 0.U32
	var $size = 0.0.F64
	while $n < limit {
		r = $zr.square().minus($zi.square()).plus(cr)
		cross = $zr.times($zi)
		$zi = cross.plus(cross).plus(ci)
		$zr = r
		$n = $n + 1
		sum = $zr.square().plus($zi.square())
		if sum.order_relative_to(bound) == After {
			$size = sum.to_f64()
			break
		}
	}
	($n, $size)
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

# A picture that is kept over a pan or a zoom (`Render.move!`), as the explorer does it. The first
# view is drawn, all of it or until a cancel; the second one goes on from it.
Move : {
	name : Str,
	width : U32,
	height : U32,
	# The size of the surface of the second view.
	next_width : U32,
	next_height : U32,
	re : F64,
	im : F64,
	span : F64,
	# With a table, for each view whose kernel takes one (`Camera.method`).
	table : Bool,
	act : Camera.View -> Camera.View,
	# The second view takes a reference at its own center.
	other : Bool,
	# The dispatches of the first view before its cancel.
	cancel : [Never, After(U64)],
	# The states that go over: all, the finished ones or none (`Math.GridParams.reuse`).
	reuse : U32,
	# At least this part of the iterations of the second picture come from the first, in percent.
	saved : U64,
	# Pixels that may differ from the same view drawn from nothing.
	allowed : U64,
}

still : Move
still = {
	name: "",
	width: 48,
	height: 32,
	next_width: 48,
	next_height: 32,
	re: -0.5,
	im: 0.0,
	span: 3.0,
	table: Bool.False,
	act: |v| v,
	other: Bool.False,
	cancel: Never,
	reuse: 2,
	saved: 0,
	allowed: 0,
}

# Near a seahorse, where perturbation runs up to the limit.
near : Move
near = { ..still, re: -0.743643887037151, im: 0.13182590420533, span: 1.0e-6 }

# A spiral at a pixel of `2^-46`, where the series starts the pixels at some 600 of 940 iterations.
# After a zoom the kept pixels started at another entry than the new ones, which moves single
# pixels at the boundary, as another reference does (fewer).
spiral : Move
spiral = { ..still, re: -0.7766105925997018, im: 0.13460896167502816, span: 4.547473508864641e-13 }

# The same place at a pixel of `2^-58`, the last one of the F32 kernel: a zoom goes on from the states of the other one. The pixels that
# may differ are those of a zoom within one kernel (`keep the series`).
edge : Move
edge = { ..spiral, span: 1.1102230246251565e-16, table: Bool.True }

moves : List(Move)
moves = [
	{ ..still, name: "keep F32, pan", act: |v| Camera.pan(v, 32, 9, -5), saved: 60 },
	{ ..still, name: "keep F32, zoom in", act: |v| Camera.zoom(v, 32, 0.5, { x: 7, y: 3 }), saved: 15 },
	{ ..still, name: "keep F32, zoom out", act: |v| Camera.zoom(v, 32, 2.0, { x: 7, y: 3 }), saved: 50 },
	{ ..still, name: "keep F32, odd size", width: 47, height: 31, next_width: 47, next_height: 31, act: |v| Camera.zoom(Camera.pan(v, 31, 4, 2), 31, 0.5, { x: -7, y: 3 }), saved: 15 },
	{ ..near, name: "keep perturbation, pan", act: |v| Camera.pan(v, 32, -7, 4), saved: 60 },
	{ ..near, name: "keep perturbation, zoom in", act: |v| Camera.zoom(v, 32, 0.5, { x: -5, y: 6 }), saved: 15 },
	{ ..near, name: "keep perturbation, zoom out", act: |v| Camera.zoom(v, 32, 2.0, { x: -5, y: 6 }), saved: 15 },
	{ ..near, name: "keep perturbation, there and back", act: |v| Camera.zoom(Camera.zoom(v, 32, 0.5, { x: 9, y: 9 }), 32, 2.0, { x: 9, y: 9 }), saved: 100 },
	{ ..near, name: "keep perturbation, wider surface", next_width: 61, act: |v| v, saved: 60 },
	{ ..near, name: "keep perturbation, higher surface", next_height: 41, act: |v| v, reuse: 0 },
	{ ..near, name: "resume perturbation after a cancel, pan", act: |v| Camera.pan(v, 32, -7, 4), cancel: After(158), saved: 30 },
	{ ..near, name: "resume perturbation after a cancel in the blocks", act: |v| Camera.pan(v, 32, 3, 1), cancel: After(91), saved: 1 },
	{ ..still, name: "resume F32 after a cancel, zoom in", act: |v| Camera.zoom(v, 32, 0.5, { x: 0, y: 0 }), cancel: After(50), saved: 5 },
	{ ..near, name: "keep the finished pixels, another reference", act: |v| Camera.pan(v, 32, -7, 4), other: Bool.True, reuse: 1, saved: 50, allowed: 150 },
	{ ..spiral, name: "keep the series, pan", act: |v| Camera.pan(v, 32, -7, 4), saved: 60 },
	{ ..spiral, name: "keep the series, zoom in", act: |v| Camera.zoom(v, 32, 0.5, { x: -5, y: 6 }), saved: 15, allowed: 40 },
	{ ..spiral, name: "keep the series, zoom out", act: |v| Camera.zoom(v, 32, 2.0, { x: -5, y: 6 }), saved: 15, allowed: 40 },
	{ ..spiral, name: "resume the series after a cancel", act: |v| Camera.pan(v, 32, -7, 4), cancel: After(75), saved: 30 },
	{ ..still, name: "keep the table, deep pan", re: 0.0, im: 1.0, span: 1.0e-30, table: Bool.True, act: |v| Camera.pan(v, 32, 11, 6), saved: 40 },
	{ ..still, name: "keep the table, deep zoom", re: 0.0, im: 1.0, span: 1.0e-30, table: Bool.True, act: |v| Camera.zoom(v, 32, 0.5, { x: 4, y: 4 }), saved: 15, allowed: 4 },
	{ ..edge, name: "from the F32 kernel to the table, zoom in", act: |v| Camera.zoom(v, 32, 0.5, { x: -5, y: 6 }), saved: 15, allowed: 40 },
	{ ..edge, name: "from the table to the F32 kernel, zoom out", span: 5.551115123125783e-17, act: |v| Camera.zoom(v, 32, 2.0, { x: -5, y: 6 }), saved: 15, allowed: 40 },
	{ ..edge, name: "from the table to the F32 kernel after a cancel", span: 5.551115123125783e-17, act: |v| Camera.zoom(v, 32, 2.0, { x: -5, y: 6 }), cancel: After(75), saved: 5, allowed: 40 },
]

moved! : Move => Str
moved! = |m| {
	(gpu, surface) = Fake.start!(m.width, m.height)
	first = camera_of(m)
	second = (m.act)(first)
	reference = reference_of(m, first, m.width, m.height)
	reference2 = if (m.other) reference_of(m, second, m.next_width, m.next_height) else reference
	target = { surface, width: m.width, height: m.height }
	problem =
		match go!(gpu, target, m, first, second, reference, reference2) {
			Ok(text) => text
			Err(Canceled) => "FAIL canceled"
			Err(Invalid(e)) => "FAIL ${e}"
		}
	"${m.name}: ${problem}\n"
}

camera_of : Move -> Camera.View
camera_of = |m| { im: number(m.im), re: number(m.re), span: FloatExp.from_f64(m.span) }

reference_of : Move, Camera.View, U32, U32 -> Camera.Reference
reference_of = |m, view, width, height| {
	request = Camera.request(view, width, height, m.table, None)
	Camera.made(request, Camera.orbit_job(request))
}

# The picture of a view with nothing drawn, as `Explorer.draw!` makes it.
blank : Move, Camera.View, Camera.Reference, U32, U32, Render.Room(GpuDevice.Buffer), U32 -> Render.Picture(GpuDevice.Buffer)
blank = |m, view, reference, width, height, room, block| {
	scale = Camera.step(view, height)
	direct = Camera.method(scale) == Direct
	{
		anchor: { im: reference.im, re: reference.re },
		block,
		height,
		kind: if (direct) Direct else Perturb,
		offset: Camera.grid_offset(Camera.offset(reference, view, scale), width, height),
		points: if (direct) 0 else Orbit.count(reference.orbit),
		room,
		view: { center_im: view.im, center_re: view.re, limit: Camera.limit(scale) + (if (m.table) 0 else 200), scale },
		width,
	}
}

go! : Fake, Render.Target(GpuDevice.Surface), Move, Camera.View, Camera.View, Camera.Reference, Camera.Reference => Try(Str, [Canceled, Invalid(Str)])
go! = |gpu, target, m, first, second, reference, reference2| {
	opts = |r, p| { look: Plain, orbit: r.orbit, pace: Fixed(40), plain: r.plain, series: r.series, table: if (m.table and Camera.method(p.view.scale) == Bla) r.table else [] }
	room = Render.room!(gpu, App, m.width * m.height)?
	start = blank(m, first, reference, m.width, m.height, room, 4)
	Host.cell_put!(1, Box.box(start))
	keep! = |p, _| {
		_ = Host.cell_take!(Host.Slot.Slot(1))
		Host.cell_put!(1, Box.box(p))
	}
	match m.cancel {
		Never => {}
		After(n) => Fake.cancel_after!(n)
	}
	drawn = Render.refine!(gpu, target, start, opts(reference, start), keep!)
	canceled = drawn.is_err()
	Fake.cancel_after!(1_000_000)
	old : Render.Picture(GpuDevice.Buffer)
	old = Box.unbox(Host.cell_take!(Host.Slot.Slot(1)))
	# What the surface shows now: after a cancel, the last pass may not be on it.
	here = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(Render.alone(old), old.view, m.width, m.height, Plain))?
	Render.show!(gpu, target, Render.alone(old), here)?
	before = Fake.state!({})
	shown = Fake.surface(before, 0)

	# During the gesture: the picture at its new place, and no iteration.
	(_, wide) = Fake.start_more!(m.next_width, m.next_height)
	next_target = { surface: wide, width: m.next_width, height: m.next_height }
	next_room = if (m.next_width * m.next_height > room.capacity) Render.room!(gpu, App, m.next_width * m.next_height)? else old.room
	next = blank(m, second, reference2, m.next_width, m.next_height, next_room, 1)
	place = Render.locate(old, next.view, next.width, next.height)
	# In the colours of the old limit, to compare them.
	seen_as = { ..next.view, limit: old.view.limit }
	there = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(Render.alone(old), seen_as, next.width, next.height, Plain))?
	Render.show!(gpu, next_target, Render.alone(old), there)?
	during = Fake.state!({})
	preview = Fake.surface(during, 1)
	expected = transformed(shown, m, place)

	# After it: on from the states.
	spare = (Render.slots!(gpu, App, m.next_width * m.next_height, 0)?).spare
	carried = (Render.move!(gpu, old, Render.alone(old), None, next, spare)?).picture
	limit = next.view.limit
	stride = if (next.kind == Perturb) 24 else 16
	items = (next.width * next.height).to_u64()
	start_states = gpu.read!(carried.room.now, 0, items * stride)?
	# The first frame of the new picture still shows the old one (in the colours of its limit).
	first_place = gpu.upload!({ usage: [Storage], owner: Task }, Render.scene_bytes(Render.alone(carried), seen_as, next.width, next.height, Plain))?
	Render.show!(gpu, next_target, Render.alone(carried), first_place)?
	kept_picture = Fake.surface(Fake.state!({}), 1)
	done = Render.refine!(gpu, next_target, carried, opts(reference2, next), |_, _| {})?
	final = Fake.surface(Fake.state!({}), 1)
	final_states = gpu.read!(done.picture.room.now, 0, items * stride)?

	# The same view from nothing, with the same reference.
	(_, alone) = Fake.start_more!(m.next_width, m.next_height)
	fresh_room = Render.room!(gpu, App, m.next_width * m.next_height)?
	_ = Render.refine!(gpu, { ..next_target, surface: alone }, { ..next, block: 1, room: fresh_room }, opts(reference2, next), |_, _| {})?
	fresh = Fake.surface(Fake.state!({}), 2)

	kept = turns(start_states, next.kind, limit)
	all = turns(final_states, next.kind, limit)
	saved = kept * 100 // all.max(1)
	differ = differing(final, fresh)
	problems = [
		if (canceled == (m.cancel != Never)) "" else "the first view was not canceled as asked",
		if (during.steps == before.steps) "" else "the preview iterates",
		if (preview == expected) "" else "the preview is not the old picture moved (${differing(preview, expected).to_str()} pixels)",
		if (kept_picture == preview) "" else "the new picture starts with other pixels than the preview (${differing(kept_picture, preview).to_str()})",
		if (distinct(preview) > 2) "" else "the preview has no detail",
		if (Render.reuse(old, next) == m.reuse) "" else "reuse ${Render.reuse(old, next).to_str()}",
		if (saved >= m.saved) "" else "${saved.to_str()}% of the iterations are reused, not ${m.saved.to_str()}%",
		if (differ <= m.allowed) "" else "differs from the view drawn from nothing in ${differ.to_str()} pixels",
		if (distinct(fresh) > 2) "" else "no detail",
	].keep_if(|p| !p.is_empty())
	verdict = if (problems.is_empty()) "ok" else "FAIL ${Str.join_with(problems, "; ")}"
	Ok("${verdict} (${saved.to_str()}% of the iterations reused, ${done.times.passes.to_str()} passes, ${differ.to_str()} of ${items.to_str()} pixels differ from the view drawn from nothing)")
}

# The iterations of states, each at most `limit`.
turns : List(U8), [Direct, Perturb], U32 -> U64
turns = |states, kind, limit| {
	# `n` of a pixel that left the disk is its field word: the count is near its whole part.
	count = |done, n| if (done == 1) n.div_trunc_by(65536) else n
	counts = if (kind == Perturb) Cpu.perturb_states(states).map(|s| count(s.done, s.n)) else Cpu.direct_states(states).map(|s| count(s.done, s.n))
	counts.fold(0.U64, |sum, n| sum + n.min(limit).to_u64())
}

# The colours of `old` as seen from `place`, by the nearest pixel; black outside.
transformed : List(U8), Move, Render.Place -> List(U8)
transformed = |old, m, place| {
	var $out = []
	for y in 0.U32..<m.next_height {
		for x in 0.U32..<m.next_width {
			column = (x.to_f64() * place.ratio + place.shift_x + 0.5).floor_to_i64_try() ?? -1
			row = (y.to_f64() * place.ratio + place.shift_y + 0.5).floor_to_i64_try() ?? -1
			inside = column >= 0 and row >= 0 and column < m.width.to_i64() and row < m.height.to_i64()
			at = if (inside) (row * m.width.to_i64() + column).to_u64_wrap() * 4 else 0
			$out = $out.concat(if (inside) old.sublist({ start: at, len: 4 }) else [0, 0, 0, 255])
		}
	}
	$out
}
