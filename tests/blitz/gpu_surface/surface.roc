app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import core.Gpu
import core.GpuDevice
import html.Html exposing [attr, el, show, text]
import core.View
import core.Ctx
import core.Io
import pf.Window

# The Blitz display path of `<canvas data-gpu>` and the surface kinds 128 to 130
# (tests/blitz/gpu_surface/run.py): a red band, the canvas and a green band, at fixed places in a
# 300x240 window. A task draws a gradient into each canvas with a kernel (`gradient`), presents
# it, and draws it again at each resize; a canvas that goes is drawn again when it comes back. Arguments: `two` a second such window at x 400; `grows` the windows grow to
# 360x300 and the canvas with them after 2.5 s; `drops` the canvas leaves after 2.5 s and comes
# back after 2.5 s more (its texture goes and a new one is made); `spins` a small animation
# draws every frame (the frame time); `plain` a box of the same size in the canvas's place,
# no canvas (the frame time without it); `dyn` the
# canvas's `data-gpu` comes from the model (an attribute op, not the template's); `big` an
# 800x400 window; `hud` a panel over the canvas and a box in its corner.
Model : { two : Bool, grows : Bool, grown : Bool, drops : Bool, canvas : Bool, spins : Bool, plain : Bool, dyn : Bool, big : Bool, hud : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	two: args.contains("two"),
	grows: args.contains("grows"),
	grown: Bool.False,
	drops: args.contains("drops"),
	canvas: Bool.True,
	spins: args.contains("spins"),
	plain: args.contains("plain"),
	dyn: args.contains("dyn"),
	big: args.contains("big"),
	hud: args.contains("hud"),
}

step! : Io(Model) => Try({}, [Canceled])
step! = |io| {
	m = io.read!(|n| n)
	if m.grows {
		io.sleep!(2500)?
		io.write!(|n| { ..n, grown: Bool.True })
	}
	if m.drops {
		io.sleep!(2500)?
		io.write!(|n| { ..n, canvas: Bool.False })
		io.sleep!(2500)?
		io.write!(|n| { ..n, canvas: Bool.True })
	}
	Ok({})
}

# Red grows to the right, green downwards, blue is one half; one invocation per pixel.
gradient : Gpu.Kernel
gradient = {
	contract: 1,
	source: Str.join_with(
		[
			"@group(0) @binding(0) var out: texture_storage_2d<rgba8unorm, write>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id: vec3<u32>) {",
			"  let size = textureDimensions(out);",
			"  if (id.x >= size.x || id.y >= size.y) { return; }",
			"  let t = vec2<f32>(id.xy) / vec2<f32>(max(size - vec2<u32>(1u), vec2<u32>(1u)));",
			"  textureStore(out, id.xy, vec4<f32>(t.x, t.y, 0.5, 1.0));",
			"}",
		],
		"\n",
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: Surface, stride: 0 }],
}

# Draw the surface `name` until the task ends. A surface on another device (BOINK_SHARED_GPU=0)
# is refused: one line, no drawing. Another error (the canvas went): again after 100 ms.
draw! : Io(Model), Str => Try({}, [Canceled])
draw! = |io, name|
	match surface!(io, name) {
		Err(Canceled) => Err(Canceled)
		Err(Unsupported(why)) => {
			io.eprint!("surface ${name}: unsupported: ${why}")
			Ok({})
		}
		Err(_) => {
			io.sleep!(100)?
			draw!(io, name)
		}
		Ok({}) => Ok({})
	}

surface! : Io(Model), Str => Try({}, GpuDevice.Error)
surface! = |io, name| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	p = gpu.pipeline!(gradient)?
	sf = device.surface!(name)?
	paint!(device, gpu, p, sf)
}

paint! : GpuDevice(Model), Gpu(Model), Gpu.Pipeline, GpuDevice.Surface => Try({}, GpuDevice.Error)
paint! = |device, gpu, p, sf| {
	gpu.dispatch_grid!(p, [Surf(sf)], { x: sf.width, y: sf.height, z: 1 })?
	device.frame!(sf)?
	next = device.resized!(sf)?
	paint!(device, gpu, p, next)
}

css : Str
css =
	\\html, body { margin: 0; background: rgb(255, 255, 255); }
	\\.band { height: 40px; }
	\\#top { background: rgb(255, 0, 0); }
	\\#bottom { background: rgb(0, 255, 0); }
	\\.surface { display: block; width: 100%; height: calc(100vh - 80px); }
	\\.layer { position: absolute; top: 40px; left: 0; right: 0; bottom: 40px; pointer-events: none; }
	\\.layer div { position: absolute; width: 60px; height: 40px; pointer-events: auto; }
	\\#panel { top: 0; left: 0; background: rgba(0, 0, 0, 0.5); }
	\\#corner { bottom: 8px; right: 8px; background: rgb(0, 0, 0); }
	\\#spin { position: absolute; top: 4px; left: 4px; width: 8px; height: 8px; background: rgb(0, 0, 0); animation: spin 1s linear infinite; }
	\\@keyframes spin { from { opacity: 1 } to { opacity: 0.5 } }

page : Str -> View(Model)
page = |name|
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("div", [attr("id", "top"), attr("class", "band")], []),
			show(|m| m.canvas and !m.plain and !m.dyn, el("canvas", [attr("class", "surface"), attr("data-gpu", name)], [])),
			show(|m| m.canvas and !m.plain and m.dyn, el("canvas", [attr("class", "surface"), Html.attr_of("data-gpu", |_| name)], [])),
			show(|m| m.canvas and m.plain, el("div", [attr("class", "surface")], [])),
			el("div", [attr("id", "bottom"), attr("class", "band")], []),
			show(|m| m.hud, el("div", [attr("class", "layer")], [el("div", [attr("id", "panel")], []), el("div", [attr("id", "corner")], [])])),
			show(|m| m.spins, el("div", [attr("id", "spin")], [])),
		],
	)

size = |title, x|
	[Window.title(title), Html.attr_of("size", |m| if m.big "800x400" else if m.grown "360x300" else "300x240")].concat(Window.position(x, 0))

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Window.window(size("Surface", 0), page("fractal")),
			show(|m| m.two, Window.window(size("Surface two", 400), page("second"))),
			Html.task("step", step!),
			Html.task("draw", |io| draw!(io, "fractal")),
			show(|m| m.two, Html.task("draw two", |io| draw!(io, "second"))),
		],
	)
