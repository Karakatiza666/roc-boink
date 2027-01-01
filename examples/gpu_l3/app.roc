app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import core.Io
import core.Encoder
import core.Gpu
import core.GpuDevice
import core.Render
import html.Html exposing [attr, el, on_click_latest, text, text_of]

# GPU compute on the web (docs/design/gpu-worker-design.md 10.1): a WGSL kernel writes a gradient
# into the GPU surface of `<canvas data-gpu="demo">` each frame, one invocation per pixel on a 2-D
# grid (`dispatch_grid!`), with the frame number in the blue channel. The button restarts the
# render task under `latest!`: the old loop is canceled and its `Task` buffer freed. Without WebGPU, the status line shows the error.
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
			"  if (id.x >= w || id.y >= h) { return; }",
			"  let x = id.x;",
			"  let y = id.y;",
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
		gpu.dispatch_grid!(pipeline, [Buf(params), Surf(sf)], { x: sf.width, y: sf.height, z: 1 })?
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

# Doubles each u32 of binding 0.
doubler : Str
doubler = Str.join_with(
	[
		"@group(0) @binding(0) var<storage, read_write> v : array<u32>;",
		"@compute @workgroup_size(64)",
		"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
		"  if (id.x < arrayLength(&v)) { v[id.x] = v[id.x] * 2u; }",
		"}",
	],
	"\n",
)

# Samples a texture of two texels between them, and left of the first one.
sample_shape : Render.Shape
sample_shape = {
	contract: 1,
	source: Str.join_with(
		[
			"@group(0) @binding(0) var tex : texture_2d<f32>;",
			"@group(0) @binding(1) var smp : sampler;",
			"@vertex fn vs(@builtin(vertex_index) n : u32) -> @builtin(position) vec4<f32> {",
			"  return vec4<f32>(f32(n & 1u) * 4.0 - 1.0, f32(n >> 1u) * 4.0 - 1.0, 0.0, 1.0);",
			"}",
			"@fragment fn fs() -> @location(0) vec4<f32> {",
			"  let middle = textureSampleLevel(tex, smp, vec2<f32>(0.5, 0.5), 0.0).r;",
			"  let outside = textureSampleLevel(tex, smp, vec2<f32>(-0.25, 0.5), 0.0).r;",
			"  return vec4<f32>(middle, outside, 0.0, 1.0);",
			"}",
		],
		"\n",
	),
	vertex: "vs",
	fragment: "fs",
	buffers: [],
	groups: [[{ binding: 0, stages: FragmentStage, kind: Texture2d }, { binding: 1, stages: FragmentStage, kind: Sampler }]],
	topology: Triangles,
	cull: None,
	depth: NoDepth,
	color_targets: [{ format: Rgba8, blend: Replace }],
}

# Writes the red and the green of the one texel of `t`, from 0 to 255.
texel : Gpu.Kernel
texel = {
	contract: 1,
	source: Str.join_with(
		[
			"@group(0) @binding(0) var t : texture_2d<f32>;",
			"@group(0) @binding(1) var<storage, read_write> out : array<u32>;",
			"@compute @workgroup_size(1) fn main() {",
			"  let c = textureLoad(t, vec2<u32>(0u, 0u), 0);",
			"  out[0] = u32(round(c.r * 255.0));",
			"  out[1] = u32(round(c.g * 255.0));",
			"}",
		],
		"\n",
	),
	entry: "main",
	workgroup: 1,
	bindings: [{ slot: 0, access: Surface, stride: 0 }, { slot: 1, access: ReadWrite, stride: 4 }],
}

# The texels have red 100 and 200. `Linear` gives 150 in the middle, and `Clamp` 100 outside.
sampled! : GpuDevice(Model), Gpu(Model) => Try(Str, GpuDevice.Error)
sampled! = |device, gpu| {
	render = Render.on(device)
	pair = device.texture!({ width: 2, height: 1, format: Rgba8, usage: [Sampled], owner: App }, [100, 0, 0, 255, 200, 0, 0, 255])?
	target = device.texture!({ width: 1, height: 1, format: Rgba8, usage: [Target, Sampled], owner: App }, [])?
	sampler = device.sampler!({ filter: Linear, wrap: Clamp })?
	pipeline = render.pipeline!(sample_shape)?
	group = render.bind_group!(pipeline, 0, [Tex(pair), Samp(sampler)])?
	_ = render.submit!(
		Encoder.new({})
			.begin_pass(Image(target), Clear({ r: 0, g: 0, b: 0, a: 1 }), NoDepth)
			.pipeline(pipeline)
			.bind_group(0, group, [])
			.draw({ vertices: 3 })
			.end_pass(),
	)?
	out = gpu.buffer!({ size: 8, usage: [Storage], owner: App })?
	gpu.dispatch!(gpu.pipeline!(texel)?, [Tex(target), Buf(out)], 1)?
	words = gpu.read!(out, 0, 8)?
	Ok("${(words.get(0) ?? 0).to_str()},${(words.get(4) ?? 0).to_str()}")
}

# One round trip of the buffer and texture kinds: upload, write, read, a texture, a stale
# handle (`Invalid`), a draw through a sampler, a doubling kernel, and one source with two
# layouts: two pipelines, each checked against its own bindings.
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
	t = device.texture!({ width: 2, height: 2, format: Rgba8, usage: [Sampled], owner: App }, List.repeat(255, 16))?
	device.free!(t.id)
	device.free!(b.id)
	stale =
		match device.read!(b, 0, 4) {
			Err(Invalid(_)) => "invalid"
			_ => "not invalid"
		}
	gpu = Gpu.on(device)
	sampled = sampled!(device, gpu)?
	k4 = { contract: 1, source: doubler, entry: "main", workgroup: 64, bindings: [{ slot: 0, access: ReadWrite, stride: 4 }] }
	p4 = gpu.pipeline!(k4)?
	p8 = gpu.pipeline!({ ..k4, bindings: [{ slot: 0, access: ReadWrite, stride: 8 }] })?
	v = gpu.upload!({ usage: [Storage], owner: App }, u32s([1, 2, 3]))?
	gpu.dispatch!(p4, [Buf(v)], 3)?
	doubled = gpu.read!(v, 0, 12)?
	layout =
		match gpu.dispatch!(p8, [Buf(v)], 3) {
			Err(Invalid(_)) => "stride invalid"
			_ => "stride not invalid"
		}
	pipelines = if (p4.id == p8.id) "one pipeline" else "two pipelines"
	Ok("read ${Str.join_with(bytes.map(|x| x.to_str()), ",")}; stale ${stale}; sampled ${sampled}; doubled ${Str.join_with(doubled.map(|x| x.to_str()), ",")}; ${pipelines}, ${layout}")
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
