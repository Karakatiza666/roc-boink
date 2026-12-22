app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.Gpu
import core.GpuDevice
import core.Io
import core.View
import html.Html exposing [attr, el, on_click_with, text, text_of]

# The shared GPU spec list (docs/design/gpu-worker-design.md 9.1, the GPU part) on one app, for
# tests/spec/specs/gpu_*.scm. Each button runs one group and writes one line into the log:
#   #kinds    open, upload and read, write, a doubling kernel, a grid dispatch, a stride mismatch,
#             a bad WGSL source, a stale handle, kinds 132 and 133
#   #hold     a task under key "hold" makes a `Task` buffer, keeps it in the model, and sleeps;
#   #stop     cancels "hold"; #probe reads the kept buffer from another task: `Invalid` (freed)
#   #long     a dispatch of a long kernel under key "long"; #stop-long cancels it; #after runs
#             a doubling kernel after it (the device still works)
#   #surface  the surface of `<canvas data-gpu="pic">` twice (one id), its size, one frame
Model : { log : List(Str), kept : List(GpuDevice.Buffer) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { log: [], kept: [] }

note! : Io(Model), Str => {}
note! = |io, line| io.write!(|m| { ..m, log: m.log.append(line) })

# A group: its line, or the error as a line.
group! : Io(Model), (Io(Model) => Try(Str, GpuDevice.Error)) => Try({}, [Canceled])
group! = |io, f!|
	match f!(io) {
		Ok(line) => {
			note!(io, line)
			Ok({})
		}
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			note!(io, GpuDevice.message(e))
			Ok({})
		}
	}

u32s : List(U32) -> List(U8)
u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

words : List(U8) -> Str
words = |bytes| {
	var $out = []
	var $i = 0
	while $i + 4 <= bytes.len() {
		byte = |k| (bytes.get($i + k) ?? 0).to_u32().shl_wrap(8 * k.to_u8_wrap())
		w = byte(0).bitwise_or(byte(1)).bitwise_or(byte(2)).bitwise_or(byte(3))
		$out = $out.append(w.to_str())
		$i = $i + 4
	}
	Str.join_with($out, ",")
}

lines : List(Str) -> Str
lines = |ls| Str.join_with(ls, "\n")

doubler : Gpu.Kernel
doubler = {
	contract: 1,
	source: lines(
		[
			"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] * 2u; }",
			"}",
		],
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
}

# v[z * 12 + y * 3 + x] = 100 z + 10 y + x, on a grid of 3 by 4 by 2.
cells : Gpu.Kernel
cells = {
	contract: 1,
	source: lines(
		[
			"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  if (id.x < 3u && id.y < 4u && id.z < 2u) { v[id.z * 12u + id.y * 3u + id.x] = 100u * id.z + 10u * id.y + id.x; }",
			"}",
		],
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: ReadWrite, stride: 4 }],
}

# A loop of `n` steps per item (binding 1: [n]), long enough to cancel during it.
spin : Gpu.Kernel
spin = {
	contract: 1,
	source: lines(
		[
			"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
			"@group(0) @binding(1) var<storage, read> n : array<u32>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  if (id.x >= arrayLength(&v)) { return; }",
			"  var x = v[id.x];",
			"  for (var i = 0u; i < n[0]; i = i + 1u) { x = x * 1664525u + 1013904223u; }",
			"  v[id.x] = x;",
			"}",
		],
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: ReadWrite, stride: 4 }, { slot: 1, access: Read, stride: 4 }],
}

kinds! : Io(Model) => Try(Str, GpuDevice.Error)
kinds! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	b = gpu.upload!({ usage: [Storage], owner: App }, u32s([1, 2, 3, 4]))?
	gpu.write!(b, 8, u32s([30]))?
	round = words(gpu.read!(b, 0, 16)?)
	p = gpu.pipeline!(doubler)?
	gpu.dispatch!(p, [Buf(b)], 4)?
	doubled = words(gpu.read!(b, 0, 16)?)
	g = gpu.buffer!({ size: 96, usage: [Storage], owner: App })?
	pc = gpu.pipeline!(cells)?
	gpu.dispatch_grid!(pc, [Buf(g)], { x: 3, y: 4, z: 2 })?
	grid = gpu.read!(g, 0, 96)?
	grid_ok = if (words(grid) == "0,1,2,10,11,12,20,21,22,30,31,32,100,101,102,110,111,112,120,121,122,130,131,132") "grid ok" else "grid ${words(grid)}"
	odd = gpu.upload!({ usage: [Storage], owner: App }, [1, 2, 3, 4, 5, 6])?
	stride =
		match gpu.dispatch!(p, [Buf(odd)], 1) {
			Err(Invalid(_)) => "stride invalid"
			_ => "stride not invalid"
		}
	bad =
		match gpu.pipeline!({ ..doubler, source: "fn main( {" }) {
			Err(Invalid(_)) => "source invalid"
			_ => "source not invalid"
		}
	gpu.free!(b.id)
	stale =
		match gpu.read!(b, 0, 4) {
			Err(Invalid(_)) => "stale invalid"
			_ => "stale not invalid"
		}
	sampler =
		match device.sampler!({ filter: Nearest, wrap: Clamp }) {
			Err(Unsupported(_)) => "132 unsupported"
			_ => "132 not unsupported"
		}
	target =
		match device.target!("pic") {
			Err(Unsupported(_)) => "133 unsupported"
			_ => "133 not unsupported"
		}
	Ok("read ${round}; doubled ${doubled}; ${grid_ok}; ${stride}; ${bad}; ${stale}; ${sampler}; ${target}")
}

hold! : Io(Model) => Try({}, [Canceled])
hold! = |io| {
	r =
		match GpuDevice.open!(io) {
			Ok(device) =>
				match device.buffer!({ size: 16, usage: [Storage], owner: Task }) {
					Ok(b) => {
						io.write!(|m| { ..m, kept: [b], log: m.log.append("holding") })
						Ok({})
					}
					Err(e) => Err(e)
				}
			Err(e) => Err(e)
		}
	match r {
		Ok({}) => io.sleep!(600000)
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			note!(io, GpuDevice.message(e))
			Ok({})
		}
	}
}

probe! : Io(Model) => Try(Str, GpuDevice.Error)
probe! = |io| {
	device = GpuDevice.open!(io)?
	kept = io.read!(|m| m.kept)
	match kept.first() {
		Ok(b) =>
			match device.read!(b, 0, 4) {
				Err(Invalid(_)) => Ok("the task buffer is freed")
				Err(e) => Err(e)
				Ok(_) => Ok("the task buffer is still there")
			}
		Err(_) => Ok("no kept buffer")
	}
}

long! : Io(Model) => Try({}, [Canceled])
long! = |io| {
	note!(io, "long started")
	group!(
		io,
		|t| {
			device = GpuDevice.open!(t)?
			gpu = Gpu.on(device)
			v = gpu.buffer!({ size: 4 * 65536, usage: [Storage], owner: Task })?
			n = gpu.upload!({ usage: [Storage], owner: Task }, u32s([20000]))?
			p = gpu.pipeline!(spin)?
			gpu.dispatch!(p, [Buf(v), Buf(n)], 65536)?
			gpu.dispatch!(p, [Buf(v), Buf(n)], 65536)?
			Ok("long ended")
		},
	)
}

after! : Io(Model) => Try(Str, GpuDevice.Error)
after! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	b = gpu.upload!({ usage: [Storage], owner: Task }, u32s([5, 6]))?
	p = gpu.pipeline!(doubler)?
	gpu.dispatch!(p, [Buf(b)], 2)?
	Ok("after the cancel: ${words(gpu.read!(b, 0, 8)?)}")
}

surface! : Io(Model) => Try(Str, GpuDevice.Error)
surface! = |io| {
	device = GpuDevice.open!(io)?
	a = device.surface!("pic")?
	b = device.surface!("pic")?
	same = if (a.id == b.id) "one surface" else "two surfaces"
	device.frame!(a)?
	Ok("${same}; ${a.width.to_str()}x${a.height.to_str()}; framed")
}

button : Str, (Model, Ctx(Model) => Model) -> View(Model)
button = |id, f| el("button", [attr("id", id), on_click_with(f)], [text(id)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("data-gpu", "pic"), attr("style", "display: block; width: 40px; height: 20px")], []),
			button("kinds", |m, ctx| {
				ctx.run!(|io| group!(io, kinds!))
				m
			}),
			button("hold", |m, ctx| {
				ctx.latest!("hold", hold!)
				m
			}),
			button("stop", |m, ctx| {
				ctx.cancel!("hold")
				m
			}),
			button("probe", |m, ctx| {
				ctx.run!(|io| group!(io, probe!))
				m
			}),
			button("long", |m, ctx| {
				ctx.latest!("long", long!)
				m
			}),
			button("stop-long", |m, ctx| {
				ctx.cancel!("long")
				{ ..m, log: m.log.append("long canceled") }
			}),
			button("after", |m, ctx| {
				ctx.run!(|io| group!(io, after!))
				m
			}),
			button("surface", |m, ctx| {
				ctx.run!(|io| group!(io, surface!))
				m
			}),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, " | "))]),
		],
	)
