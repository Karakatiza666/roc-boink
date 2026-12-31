app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Gpu
import core.GpuDevice
import core.Io
import core.Lens
import core.View
import dvui.Dvui

# Controls over the picture of a game (tests/dvui/gpu/run.sh): a `stack` whose first child is the GPU canvas and fills it,
# and a translucent panel and a button at their `anchor`. The game counts the presses of the mouse that it gets.
Game : { surfaces : List(GpuDevice.Surface), presses : U64 }

Model : { game : Game, taps : U64, shown : Str, done : Str }

# One colour over the surface.
painter : Gpu.Kernel
painter = {
	contract: 1,
	source: Str.join_with(
		[
			"@group(0) @binding(0) var pic : texture_storage_2d<rgba8unorm, write>;",
			"@compute @workgroup_size(64)",
			"fn main(@builtin(global_invocation_id) id : vec3<u32>) {",
			"  let d = textureDimensions(pic);",
			"  if (id.x >= d.x || id.y >= d.y) { return; }",
			"  textureStore(pic, vec2<i32>(i32(id.x), i32(id.y)), vec4<f32>(1.0, 0.0, 0.0, 1.0));",
			"}",
		],
		"\n",
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: Surface, stride: 0 }],
}

step : Game, Frame.Input -> Game
step = |g, input| if (input.controls.button_pressed(Primary)) { ..g, presses: g.presses + 1 } else g

out : Game -> Frame.Out
out = |_| { commands: [], changed: 0, run: Continue, on_arrival: Bool.False }

game : Frame.Loop(Model)
game = Frame.loop({ surface: "pic", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)

paint! : Io(Model) => Try({}, GpuDevice.Error)
paint! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	sf = device.surface!("pic")?
	p = gpu.pipeline!(painter)?
	gpu.dispatch_grid!(p, [Surf(sf)], { x: sf.width, y: sf.height, z: 1 })?
	device.frame!(sf)?
	io.write!(|m| { ..m, done: "painted" })
	Ok({})
}

run! : Io(Model) => Try({}, [Canceled])
run! = |io|
	match paint!(io) {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, done: GpuDevice.message(e) })
			Ok({})
		}
	}

view : View(Model)
view =
	Dvui.window(
		[Dvui.id("main"), Dvui.title("Hud"), Dvui.size(360, 260)],
		[
			Dvui.stack(
				[Dvui.id("hud"), Dvui.width(Fill), Dvui.height(Fill)],
				[
					Dvui.canvas([Dvui.id("pic"), Dvui.gpu("pic"), Dvui.width(Fill), Dvui.height(Fill)], |_| []),
					Dvui.row(
						[Dvui.id("panel"), Dvui.anchor(Top), Dvui.style("background: rgba(0, 0, 255, 0.5)"), Dvui.pad(8), Dvui.gap(6)],
						[
							Dvui.button(
								[
									Dvui.id("paint"),
									Dvui.on_click_with(
										|m, ctx| {
											ctx.run!(run!)
											m
										},
									),
								],
								[Dvui.text("paint")],
							),
							Dvui.button([Dvui.id("show"), Dvui.on_click(|m| { ..m, shown: "presses ${m.game.presses.to_str()}, taps ${m.taps.to_str()}" })], [Dvui.text("show")]),
						],
					),
					Dvui.label([Dvui.id("shown"), Dvui.anchor(Left)], [Dvui.text_of(|m| m.shown)]),
					Dvui.label([Dvui.id("done"), Dvui.anchor(BottomLeft)], [Dvui.text_of(|m| m.done)]),
					Dvui.button([Dvui.id("jump"), Dvui.anchor(BottomRight), Dvui.on_click(|m| { ..m, taps: m.taps + 1 })], [Dvui.text("jump")]),
				],
			),
		],
	)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { game: { surfaces: [], presses: 0 }, taps: 0, shown: "", done: "" }

main = App.{ init!, view, game }
