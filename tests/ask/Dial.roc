import core.Ctx
import core.Encoder
import core.Frame
import core.GpuDevice
import core.Io
import core.Lens

# The game of tests/ask/ask.mjs. Each frame adds one tick and its time, and the picture is red, or blue after an odd number
# of ticks.
Dial := [].{
	Model : { game : Dial.World, note : Str }

	World : { ticks : U64, ns : U64, men : List({ name : Str, hp : U32 }), surface : List(GpuDevice.Surface), fault : Str }

	start! : Ctx(Dial.Model) => Dial.Model
	start! = |ctx| {
		ctx.run!(
			|io|
				match surface!(io) {
					Ok({}) => Ok({})
					Err(Canceled) => Err(Canceled)
					Err(e) => {
						io.write!(|m| { ..m, game: { ..m.game, fault: GpuDevice.message(e) } })
						Ok({})
					}
				},
		)
		{ game: { ticks: 0, ns: 0, men: List.from_iter(U32.to(1, 40).map(|n| { name: "man ${n.to_str()}", hp: n })), surface: [], fault: "" }, note: "a, \"b\" }" }
	}

	loop : Frame.Loop(Dial.Model)
	loop = Frame.loop({ surface: "dial", at: "game", labels: [], ui_every_ns: 0 }, Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }), step, out)
}

surface! : Io(Dial.Model) => Try({}, GpuDevice.Error)
surface! = |io| {
	device = GpuDevice.open!(io)?
	made = device.target!("dial")?
	io.write!(|m| { ..m, game: { ..m.game, surface: [made] } })
	Ok({})
}

step : Dial.World, Frame.Input -> Dial.World
step = |w, i| if (w.surface.is_empty()) w else { ..w, ticks: w.ticks + 1, ns: w.ns + i.gap_ns }

out : Dial.World -> Frame.Out
out = |w| {
	commands = match w.surface {
		[s] => {
			odd = w.ticks % 2 == 1
			Encoder.new({}).begin_pass(Screen(s), Clear({ r: if (odd) 0 else 1, g: 0, b: if (odd) 1 else 0, a: 1 }), NoDepth).end_pass().bytes()
		}
		_ => []
	}
	{ commands, changed: 0, run: Continue, on_arrival: Bool.False }
}
