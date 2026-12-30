app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Gpu
import core.GpuDevice
import core.Io
import core.View
import dvui.Dvui

# A `<canvas gpu>` on the desktop (tests/dvui/gpu/run.sh): a button runs a kernel into the
# surface and calls `frame!`. The DVUI GPU host draws the surface's texture in DVUI's pass,
# under the canvas's shapes. Escape takes the canvas away and brings it back. The plain window
# host has no GPU and answers `Unsupported`.
Model : { frames : U64, is_hidden : Bool, log : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { frames: 0, is_hidden: False, log: "" }

# Red by x, green by y, blue from the kernel.
paint : Str -> Gpu.Kernel
paint = |blue| {
	contract: 1,
	source: Str.join_with(
		[
			"@group(0) @binding(0) var pic : texture_storage_2d<rgba8unorm, write>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  let d = textureDimensions(pic);",
			"  if (id.x >= d.x || id.y >= d.y) { return; }",
			"  textureStore(pic, vec2<i32>(i32(id.x), i32(id.y)), vec4<f32>(f32(id.x) / f32(d.x), f32(id.y) / f32(d.y), ${blue}, 1.0));",
			"}",
		],
		"\n",
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: Surface, stride: 0 }],
}

draw! : Io(Model), Str => Try({}, GpuDevice.Error)
draw! = |io, blue| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	sf = device.surface!("pic")?
	p = gpu.pipeline!(paint(blue))?
	gpu.dispatch_grid!(p, [Surf(sf)], { x: sf.width, y: sf.height, z: 1 })?
	device.frame!(sf)?
	io.write!(|m| { ..m, frames: m.frames + 1, log: "framed ${(m.frames + 1).to_str()}: ${sf.width.to_str()}x${sf.height.to_str()}" })
	Ok({})
}

run! : Io(Model), Str => Try({}, [Canceled])
run! = |io, blue| {
	match draw!(io, blue) {
		Ok({}) => {}
		Err(Canceled) => return Err(Canceled)
		Err(e) => io.write!(|m| { ..m, log: GpuDevice.message(e) })
	}
	Ok({})
}

button : Str, Str -> View(Model)
button = |name, blue|
	Dvui.button(
		[
			Dvui.id(name),
			Dvui.on_click_with(
				|m, ctx| {
					ctx.run!(|io| run!(io, blue))
					m
				},
			),
		],
		[Dvui.text(name)],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.id("main"), Dvui.title("Canvas"), Dvui.size(360, 260)],
		[
			Dvui.column(
				[Dvui.width(Fill), Dvui.height(Fill), Dvui.pad(8), Dvui.gap(6)],
				[
					Dvui.show(
						|m| !m.is_hidden,
						Dvui.canvas(
							[Dvui.id("pic"), Dvui.gpu("pic"), Dvui.width(Px(200)), Dvui.height(Px(100))],
							|_| [Rect({ x: 10, y: 10, w: 40, h: 20, fill: Token(Primary) })],
						),
					),
					Dvui.shortcut([], Escape, |m| { ..m, is_hidden: !m.is_hidden }),
					Dvui.row([Dvui.gap(6)], [button("paint", "0.0"), button("blue", "1.0")]),
					Dvui.label([Dvui.id("log")], [Dvui.text_of(|m| m.log)]),
				],
			),
		],
	)
