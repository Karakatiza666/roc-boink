app [Model, main] {
	bigfloat: "https://github.com/Karakatiza666/roc-bigfloat/releases/download/0.1.2/GF5UGP98BN1RekecLkpGTx2zDgpSQf1UxWozovFeMk2i.tar.zst",
	core: "../../packages/core/main.roc",
	floatexp: "https://github.com/Karakatiza666/roc-floatexp/releases/download/0.1.1/A8bKnpcZ6uxcRnyEDW9kecojKZVj9k24k4KpfaWsEdqm.tar.zst",
	html: "../../packages/html/main.roc",
	mandelbrot: "../../packages/mandelbrot/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Codec
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.View
import core.Worker
import html.Html exposing [attr, el, on_click_with, text, text_of]
import bigfloat.BigFloat
import floatexp.FloatExp
import mandelbrot.Bla
import mandelbrot.Camera
import mandelbrot.Cpu
import mandelbrot.Math
import mandelbrot.Orbit
import mandelbrot.Render
import mandelbrot.Series

# The GPU readback test of packages/mandelbrot (tests/spec/specs/gpu_mandelbrot.scm): a button
# per view draws it with `render!` on the device's `Gpu` handle into a 48 by 32 canvas, reads the
# final states back, and compares them with the CPU twin of the same kernel run to the end. A
# line per view: the pixels whose iteration count differs, against a bound that
# docs/design/gpu-worker-design.md 8.3 records. A view with a table builds it with a
# `core.Worker` job. The `4k` button draws a 3840 by 2160 surface, more pixels than one 1-D
# dispatch, and compares the states of a few pixels with `Math.shallow` at their index.
Model : { log : List(Str) }

main = App.{ init!, view, jobs: [Worker.entry(bla_job)] }

bla_job : Worker.Job(List(U8), List(U8))
bla_job = Worker.job("bla", Codec.bytes("application/octet-stream"), Codec.bytes("application/octet-stream"), Bla.job)

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [] }

# `core.Gpu` without the present. Chromium on SwiftShader loses the device at the first present
# of a WebGPU canvas (tests/e2e/gpu_web.mjs), so the views below draw through this handle: the
# kernels run and write the surface's storage texture, and nothing is presented. The `present`
# button (no spec clicks it) gives `render!` the plain `core.Gpu`.
Quiet(s) := { gpu : Gpu(s) }.{
	upload! : Quiet(s), { usage : List(GpuDevice.Usage), owner : GpuDevice.Owner }, List(U8) => Try(GpuDevice.Buffer, GpuDevice.Error)
	upload! = |q, o, bytes| q.gpu.upload!(o, bytes)

	buffer! : Quiet(s), { size : U64, usage : List(GpuDevice.Usage), owner : GpuDevice.Owner } => Try(GpuDevice.Buffer, GpuDevice.Error)
	buffer! = |q, o| q.gpu.buffer!(o)

	pipeline! : Quiet(s), Gpu.Kernel => Try(Gpu.Pipeline, GpuDevice.Error)
	pipeline! = |q, k| q.gpu.pipeline!(k)

	submit! : Quiet(s), Encoder => Try(Frame.Arrivals, GpuDevice.Error)
	submit! = |q, list| q.gpu.submit!(list)

	send! : Quiet(s), Encoder, { ahead : U32 } => Try(Gpu.Sent, GpuDevice.Error)
	send! = |q, list, o| q.gpu.send!(list, o)

	wait! : Quiet(s), Gpu.Sent => Try(Gpu.Done, GpuDevice.Error)
	wait! = |q, sent| q.gpu.wait!(sent)

	read! : Quiet(s), GpuDevice.Buffer, U64, U64 => Try(List(U8), GpuDevice.Error)
	read! = |q, b, offset, len| q.gpu.read!(b, offset, len)

	frame! : Quiet(s), GpuDevice.Surface => Try({}, GpuDevice.Error)
	frame! = |_, _| Ok({})
}

# A view of the test: its name, its center, the size of a pixel, the method and the bound.
Shot : { name : Str, re : F64, im : F64, step : F64, limit : U32, perturb : Bool, series : Bool, table : Bool, bound : U64 }

direct : Shot
direct = { name: "direct", re: -0.5, im: 0.0, step: 0.06, limit: 200, perturb: Bool.False, series: Bool.False, table: Bool.False, bound: 0 }

shallow : Shot
shallow = { name: "perturb", re: -0.75, im: 0.1, step: 0.004, limit: 300, perturb: Bool.True, series: Bool.False, table: Bool.False, bound: 0 }

deep : Shot
deep = { name: "deep", re: 0.0, im: 1.0, step: 1.0e-50, limit: 300, perturb: Bool.True, series: Bool.False, table: Bool.False, bound: 0 }

bla : Shot
bla = { name: "bla", re: 0.001643721971153, im: -0.822467633298876, step: 1.0e-11, limit: 3000, perturb: Bool.True, series: Bool.False, table: Bool.True, bound: 0 }

# A spiral at a pixel of `2^-46`: the kernel of `shallow`, whose pixels start after the series (`Series`).
series : Shot
series = { name: "series", re: -0.7766105925997018, im: 0.13460896167502816, step: 1.4210854715202004e-14, limit: 2200, perturb: Bool.True, series: Bool.True, table: Bool.False, bound: 0 }

number : F64 -> BigFloat
number = |x| BigFloat.from_f64(x, 5) ?? BigFloat.zero(5)

shoot! : Io(Model), Shot => Try(Str, GpuDevice.Error)
shoot! = |io, shot| {
	device = GpuDevice.open!(io)?
	surface = device.surface!("pic")?
	gpu = Gpu.on(device)
	area = { center_re: number(shot.re), center_im: number(shot.im), limit: shot.limit, scale: FloatExp.from_f64(shot.step) }
	orbit = if (shot.perturb) Orbit.reference(area) else []
	method = if (shot.perturb) Perturb else Direct
	table =
		if shot.table {
			match Worker.ask!(io, {}, bla_job, Bla.input(orbit, Bla.radius(area.scale, surface.width, surface.height, 2))) {
				Ok(bytes) => bytes
				Err(Canceled) => return Err(Canceled)
				Err(e) => return Err(Invalid(Worker.message(e)))
			}
		} else {
			[]
		}
	list = if (shot.series) Series.bytes(Series.entries(Cpu.orbit_points(orbit))) else []
	first = Series.start(list, { limit: shot.limit, reach: Camera.reach(area.scale, surface.width, surface.height, { x: 0, y: 0 }), step: area.scale })
	starts = if (shot.table) Bla.starts(orbit.len() // 12).to_u32_wrap() else 0
	drawn = Render.render!(Quiet.({ gpu: gpu }), { surface, width: surface.width, height: surface.height }, area, orbit, { chunk: 60, coarse: 2, look: Full, method, offset: { x: 0, y: 0 }, series: list, table })?
	count = surface.width.to_u64() * surface.height.to_u64()
	stride = if (shot.perturb) 6 else 4
	got =
		match drawn.state {
			[buffer] => gpu.read!(buffer, 0, count * stride * 4)?
			_ => []
		}
	zeros = List.repeat(0, count * stride * 4)
	want =
		if shot.perturb {
			params = Cpu.perturb_params_bytes({ ..Cpu.perturb_view, bla: starts, block: 1, chunk: shot.limit, height: surface.height, limit: shot.limit, off_x: 0, off_y: 0, orbit_len: (orbit.len() // 12).to_u32_wrap(), s1i: first.s1i, s1r: first.s1r, s2i: first.s2i, s2r: first.s2r, s3i: first.s3i, s3r: first.s3r, shrink: first.shrink, skip: first.skip, step_e: area.scale.e, step_m: area.scale.m, width: surface.width })
			# The kernel that `render!` takes: F32 alone where that is enough.
			if (!shot.table and area.scale.e >= -60) Cpu.shallow(params, Orbit.plain(orbit), zeros, count) else Cpu.perturb(orbit, params, zeros, table, count)
		} else {
			# In the passes of `render!`: `Math.direct` looks for a `z` that comes back within one
			# pass, so which pixels it proves inside depends on them.
			params = Cpu.direct_params_bytes({ block: 1, chunk: 60, ci: shot.im.to_f32_wrap(), cr: shot.re.to_f32_wrap(), fresh: 0, height: surface.height, limit: shot.limit, off_x: 0, off_y: 0, step: shot.step.to_f32_wrap(), width: surface.width })
			var $state = zeros
			for _ in 0.U32..<(shot.limit + 59) // 60 {
				$state = Cpu.direct(params, $state, count)
			}
			$state
		}
	counts = |bytes|
		if shot.perturb {
			Cpu.perturb_states(bytes).map(|s| (s.done, s.n))
		} else {
			Cpu.direct_states(bytes).map(|s| (s.done, s.n))
		}
	a = counts(got)
	b = counts(want)
	var $differ = 0.U64
	var $unfinished = 0.U64
	var $values = []
	for i in 0.U64..<count {
		(done, n) = a.get(i) ?? (0, 0)
		(_, expected) = b.get(i) ?? (0, 0)
		if n != expected {
			$differ = $differ + 1
		}
		if done == 0 {
			$unfinished = $unfinished + 1
		}
		if !$values.contains(n) {
			$values = $values.append(n)
		}
	}
	detail = if ($values.len() > 3) "detail" else "no detail"
	words_got = Cpu.words_of(got)
	words_want = Cpu.words_of(want)
	var $words = 0.U64
	for i in 0.U64..<words_want.len() {
		if (words_got.get(i) ?? 0) != (words_want.get(i) ?? 0) {
			$words = $words + 1
		}
	}
	verdict = if ($differ <= shot.bound and $unfinished == 0 and a.len() == count and (first.skip > 0) == shot.series) "ok" else "FAIL"
	Ok("${shot.name} ${verdict}: ${surface.width.to_str()}x${surface.height.to_str()}, ${$differ.to_str()} counts differ, ${$words.to_str()} of ${words_want.len().to_str()} state words differ, ${$unfinished.to_str()} unfinished, ${detail}")
}

# The state of a pixel before the first pass.
Fresh := { tag : {} }.{
	at : Fresh, U32 -> Math.PerturbState
	at = |_, _| { done: 0, dze: 0, dzi: 0, dzr: 0, k: 0, n: 0 }
}

# A 3840 by 2160 surface: 8294400 pixels, past the 4194240 of one 1-D dispatch, and states of
# 199 MB, past the default binding limit of a device.
four_k! : Io(Model) => Try(Str, GpuDevice.Error)
four_k! = |io| {
	device = GpuDevice.open!(io)?
	surface = device.surface!("big")?
	gpu = Gpu.on(device)
	area = { center_re: number(-0.75), center_im: number(0.1), limit: 40, scale: FloatExp.from_f64(0.0008) }
	orbit = Orbit.reference(area)
	drawn = Render.render!(Quiet.({ gpu: gpu }), { surface, width: surface.width, height: surface.height }, area, orbit, { chunk: 40, coarse: 4, look: Full, method: Perturb, offset: { x: 0, y: 0 }, series: [], table: [] })?
	params : Math.PerturbParams
	params = {
		..Cpu.perturb_view,
		bla: 0,
		block: 1,
		chunk: 40,
		height: surface.height,
		limit: 40,
		off_x: 0,
		off_y: 0,
		orbit_len: (orbit.len() // 12).to_u32_wrap(),
		step_e: area.scale.e,
		step_m: area.scale.m,
		width: surface.width,
	}
	inputs = { params: Cpu.Buf.from_list([params]), plain: Cpu.Buf.from_list(Cpu.plain_points(Orbit.plain(orbit))), state: Fresh.({ tag: {} }) }
	var $differ = 0.U64
	var $values = []
	for index in [0, 4194239, 4194240, 5000001, 6000000, 7000123, 8294399] {
		want = Math.shallow(index.to_u32_wrap(), inputs)
		got =
			match drawn.state {
				[buffer] => gpu.read!(buffer, index * 24, 24)?
				_ => []
			}
		if got != Cpu.perturb_bytes(want) {
			$differ = $differ + 1
		}
		if !$values.contains(want.n) {
			$values = $values.append(want.n)
		}
	}
	detail = if ($values.len() > 3) "detail" else "no detail"
	verdict = if ($differ == 0) "ok" else "FAIL"
	Ok("4k ${verdict}: ${surface.width.to_str()}x${surface.height.to_str()}, ${$differ.to_str()} of 7 states differ, ${detail}")
}

big! : Io(Model) => Try({}, [Canceled])
big! = |io| {
	line =
		match four_k!(io) {
			Ok(done) => Ok(done)
			Err(Canceled) => Err(Canceled)
			Err(e) => Ok("4k FAIL: ${GpuDevice.message(e)}")
		}?
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

present! : Io(Model) => Try({}, [Canceled])
present! = |io| {
	done =
		match GpuDevice.open!(io) {
			Ok(device) =>
				match device.surface!("pic") {
					Ok(surface) => Render.render!(Gpu.on(device), { surface, width: surface.width, height: surface.height }, home, [], Render.options)
					Err(e) => Err(e)
				}
			Err(e) => Err(e)
		}
	match done {
		Ok(_) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, log: m.log.append(GpuDevice.message(e)) })
			Ok({})
		}
	}
}

home : Orbit.View
home = { center_re: number(-0.5), center_im: number(0.0), limit: 200, scale: FloatExp.from_f64(0.06) }

shot! : Io(Model), Shot => Try({}, [Canceled])
shot! = |io, shot| {
	line =
		match shoot!(io, shot) {
			Ok(done) => Ok(done)
			Err(Canceled) => Err(Canceled)
			Err(e) => Ok("${shot.name} FAIL: ${GpuDevice.message(e)}")
		}?
	io.write!(|m| { ..m, log: m.log.append(line) })
	Ok({})
}

button : Shot -> View(Model)
button = |shot|
	el(
		"button",
		[
			attr("id", shot.name),
			on_click_with(
				|m, ctx| {
					ctx.run!(|io| shot!(io, shot))
					m
				},
			),
		],
		[text(shot.name)],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "pic"), attr("style", "display: block; width: 48px; height: 32px")], []),
			el("canvas", [attr("data-gpu", "big"), attr("style", "display: block; width: 3840px; height: 2160px")], []),
			button(direct),
			button(shallow),
			button(deep),
			button(bla),
			button(series),
			el(
				"button",
				[
					attr("id", "four-k"),
					on_click_with(
						|m, ctx| {
							ctx.run!(big!)
							m
						},
					),
				],
				[text("4k")],
			),
			el(
				"button",
				[
					attr("id", "present"),
					on_click_with(
						|m, ctx| {
							ctx.run!(present!)
							m
						},
					),
				],
				[text("present")],
			),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
