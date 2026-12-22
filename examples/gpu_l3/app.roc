app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import core.Io
import core.Gpu
import core.GpuDevice
import html.Html exposing [attr, el, on_click_latest, text, text_of]

# Spike S0 of docs/design/gpu-worker-design.md (10.1): a WGSL kernel writes a gradient into the
# GPU surface of `<canvas data-gpu="demo">` each frame, with the frame number in the blue
# channel. The button restarts the render task under `latest!`: the old loop is canceled and
# its `Task` buffer freed. Without WebGPU, the status line shows the error.
Model : { status : Str, runs : U64, frames : U64, size : Str, check : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, ctx| {
	ctx.latest!("render", render!)
	ctx.run!(watch!)
	ctx.run!(self_check!)
	{ status: "starting", runs: 1, frames: 0, size: "", check: "" }
}

# Binding 0: [frame, width, height] as u32; binding 1: the surface.
gradient : Gpu.Kernel
gradient = {
	contract: 1,
	source: Str.join_with(
		[
			"@group(0) @binding(0) var<storage, read> params : array<u32>;",
			"@group(0) @binding(1) var out : texture_storage_2d<rgba8unorm, write>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  let w = params[1];",
			"  let h = params[2];",
			"  if (id.x >= w * h) { return; }",
			"  let x = id.x % w;",
			"  let y = id.x / w;",
			"  let t = f32(params[0] % 256u) / 255.0;",
			"  textureStore(out, vec2<i32>(i32(x), i32(y)), vec4<f32>(f32(x) / f32(w), f32(y) / f32(h), t, 1.0));",
			"}",
		],
		"\n",
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: Read, stride: 4 }, { slot: 1, access: Surface, stride: 0 }],
}

# Little-endian u32 words.
u32s : List(U32) -> List(U8)
u32s = |ws| ws.fold([], |acc, w| acc.concat([w.to_u8_wrap(), w.shr_zf_wrap(8).to_u8_wrap(), w.shr_zf_wrap(16).to_u8_wrap(), w.shr_zf_wrap(24).to_u8_wrap()]))

# The render loop: one dispatch and one frame per display frame.
render! : Io(Model) => Try({}, [Canceled])
render! = |io|
	match draw!(io) {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, status: GpuDevice.message(e) })
			Ok({})
		}
	}

draw! : Io(Model) => Try({}, GpuDevice.Error)
draw! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	pipeline = gpu.pipeline!(gradient)?
	params = gpu.buffer!({ size: 12, usage: [Storage], owner: Task })?
	io.write!(|m| { ..m, status: "running" })
	var $frame = 0.U32
	while Bool.True {
		sf = device.surface!("demo")?
		gpu.write!(params, 0, u32s([$frame, sf.width, sf.height]))?
		gpu.dispatch!(pipeline, [Buf(params), Surf(sf)], sf.width * sf.height)?
		gpu.frame!(sf)?
		$frame = $frame + 1
		io.write!(|m| { ..m, frames: m.frames + 1 })
	}
}

# The size of the surface, from `resized!`.
watch! : Io(Model) => Try({}, [Canceled])
watch! = |io|
	match watch_size!(io) {
		Err(Canceled) => Err(Canceled)
		_ => Ok({})
	}

watch_size! : Io(Model) => Try({}, GpuDevice.Error)
watch_size! = |io| {
	device = GpuDevice.open!(io)?
	var $sf = device.surface!("demo")?
	while Bool.True {
		size = "${$sf.width.to_str()}x${$sf.height.to_str()}"
		io.write!(|m| { ..m, size })
		$sf = device.resized!($sf)?
	}
}

# One round trip of the buffer and texture kinds: upload, write, read, a texture, a stale
# handle (`Invalid`) and a stage 2 kind (`Unsupported`).
self_check! : Io(Model) => Try({}, [Canceled])
self_check! = |io| {
	check =
		match check_kinds!(io) {
			Ok(s) => s
			Err(Canceled) => return Err(Canceled)
			Err(e) => GpuDevice.message(e)
		}
	io.write!(|m| { ..m, check })
	Ok({})
}

check_kinds! : Io(Model) => Try(Str, GpuDevice.Error)
check_kinds! = |io| {
	device = GpuDevice.open!(io)?
	b = device.upload!({ usage: [Storage], owner: App }, [1, 2, 3, 4, 5, 6, 7, 8])?
	device.write!(b, 4, [9, 9, 9, 9])?
	bytes = device.read!(b, 0, 8)?
	t = device.texture!({ width: 2, height: 2, format: Rgba8, usage: [Sampled], mips: Bool.False, owner: App }, List.repeat(255, 16))?
	device.free!(t.id)
	device.free!(b.id)
	stale =
		match device.read!(b, 0, 4) {
			Err(Invalid(_)) => "invalid"
			_ => "not invalid"
		}
	stage2 =
		match device.sampler!({ filter: Linear, wrap: Clamp }) {
			Err(Unsupported(_)) => "unsupported"
			_ => "not unsupported"
		}
	Ok("read ${Str.join_with(bytes.map(|x| x.to_str()), ",")}; stale ${stale}; sampler ${stage2}")
}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("canvas", [attr("id", "demo"), attr("data-gpu", "demo"), attr("style", "display: block; width: 50vw; height: 30vh")], []),
			el("button", [attr("id", "restart"), on_click_latest("render", |m| { ..m, runs: m.runs + 1 }, render!)], [text("Restart")]),
			el("p", [attr("id", "status")], [text_of(|m| m.status)]),
			el("p", [attr("id", "frames")], [text_of(|m| m.frames.to_str())]),
			el("p", [attr("id", "size")], [text_of(|m| m.size)]),
			el("p", [attr("id", "check")], [text_of(|m| m.check)]),
			el("p", [attr("id", "runs")], [text_of(|m| m.runs.to_str())]),
		],
	)
