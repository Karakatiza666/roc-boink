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
import core.Worker
import dvui.Dvui

# The frame loop of `main.game` on the DVUI GPU host (tests/dvui/gpu/run.sh). Every third vsync
# turn paints the canvas, reads a word back and posts to a service; the other turns have an empty
# list. The answers come back in vsync and arrival turns.
Game : {
	surfaces : List(GpuDevice.Surface),
	buffers : List(GpuDevice.Buffer),
	paints : List(Gpu.Pipeline),
	ports : List(U32),
	commands : List(U8),
	read : Bool,
	mail : Bool,
	arrival : Bool,
}

Model : { game : Game, shown : Str, done : Str }

# The sum of the bytes so far, answered as one byte.
adder : Worker.Service
adder = Worker.service(
	"adder",
	|_| Ok(0.U64),
	|n, msg| {
		next = msg.fold(n, |a, b| a + b.to_u64())
		(next, [next.to_u8_wrap()])
	},
)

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
			"  textureStore(pic, vec2<i32>(i32(id.x), i32(id.y)), vec4<f32>(0.0, 0.5, 1.0, 1.0));",
			"}",
		],
		"\n",
	),
	entry: "main",
	workgroup: 64,
	bindings: [{ slot: 0, access: Surface, stride: 0 }],
}

work : Game, U64 -> List(U8)
work = |g, frame|
	match (g.surfaces.first(), g.buffers.first(), g.paints.first(), g.ports.first()) {
		(Ok(sf), Ok(b), Ok(p), Ok(port)) =>
			Encoder.new({})
				.dispatch_grid(p, { x: sf.width, y: sf.height, z: 1 }, 1)
				.bind(sf.id)
				.write_buffer(b, 0, [1, 0, 0, 0])
				.read_buffer(b, 0, 4, { tag: 1, stamp: frame })
				.post(port, frame, [1])
				.bytes()
		_ => []
	}

step : Game, Frame.Input -> Game
step = |g, input| {
	n = match input.turn {
		Vsync => 0
		Arrival(k) => k
	}
	read = input.readbacks.fold(Bool.False, |_, r| r.status == 200)
	mail = input.mail.fold(Bool.False, |_, r| r.status == 200)
	commands = if (n == 0 and input.frame % 3 == 0) work(g, input.frame) else []
	{ ..g, commands, read: g.read or read, mail: g.mail or mail, arrival: g.arrival or (n > 0 and (read or mail)) }
}

out : Game -> Frame.Out
out = |g| { commands: g.commands, changed: 0, run: Continue, on_arrival: Bool.True }

game : Frame.Loop(Model)
game = Frame.loop(
	{ surface: "pic", at: "game", labels: [], ui_every_ns: 0 },
	Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
	step,
	out,
)

setup! : Io(Model) => Try({}, GpuDevice.Error)
setup! = |io| {
	device = GpuDevice.open!(io)?
	gpu = Gpu.on(device)
	sf = device.surface!("pic")?
	b = gpu.buffer!({ size: 4, usage: [Storage, CopySrc, CopyDst], owner: App })?
	p = gpu.pipeline!(painter)?
	match Worker.open!(io, adder, []) {
		Ok(port) => {
			id = Worker.port_id(port)
			io.write!(|m| { ..m, game: { ..m.game, surfaces: [sf], buffers: [b], paints: [p], ports: [id] }, done: "ready" })
		}
		Err(e) => io.write!(|m| { ..m, done: Worker.message(e) })
	}
	Ok({})
}

run! : Io(Model) => Try({}, [Canceled])
run! = |io|
	match setup!(io) {
		Ok({}) => Ok({})
		Err(Canceled) => Err(Canceled)
		Err(e) => {
			io.write!(|m| { ..m, done: GpuDevice.message(e) })
			Ok({})
		}
	}

yes : Bool -> Str
yes = |b| if (b) "yes" else "no"

view : View(Model)
view =
	Dvui.window(
		[Dvui.id("main"), Dvui.title("Loop"), Dvui.size(360, 260), Dvui.latency(Smooth)],
		[
			Dvui.column(
				[Dvui.width(Fill), Dvui.height(Fill), Dvui.pad(8), Dvui.gap(6)],
				[
					Dvui.canvas([Dvui.id("pic"), Dvui.gpu("pic"), Dvui.width(Px(200)), Dvui.height(Px(100))], |_| []),
					Dvui.row(
						[Dvui.gap(6)],
						[
							Dvui.button(
								[
									Dvui.id("setup"),
									Dvui.on_click_with(
										|m, ctx| {
											ctx.run!(run!)
											m
										},
									),
								],
								[Dvui.text("setup")],
							),
							Dvui.button(
								[
									Dvui.id("show"),
									Dvui.on_click(|m| { ..m, shown: "read ${yes(m.game.read)}, mail ${yes(m.game.mail)}, arrival ${yes(m.game.arrival)}" }),
								],
								[Dvui.text("show")],
							),
						],
					),
					Dvui.label([Dvui.id("done")], [Dvui.text_of(|m| m.done)]),
					Dvui.label([Dvui.id("shown")], [Dvui.text_of(|m| m.shown)]),
				],
			),
		],
	)

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	game: { surfaces: [], buffers: [], paints: [], ports: [], commands: [], read: Bool.False, mail: Bool.False, arrival: Bool.False },
	shown: "",
	done: "",
}

main = App.{ init!, view, game, services: [adder] }
