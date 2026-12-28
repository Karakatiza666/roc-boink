app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.Template
import core.View
import Game

# `Post` and `Frame.Raw.mail` on the macOS engine (tests/macos/frame-service.steps): the frame loop
# posts to a service of the app and logs what comes back. tests/spec/service_frame is the test of
# the other hosts.
Model : Game.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "", at: "game", labels: [], ui_every_ns: 0 }, game_lens, step, out), services: [Game.adder] }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Game.init!(args, ctx)

view : View(Model)
view = Game.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Game.ops

game_lens : Lens(Model, Game.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

# `PORT:STAMP STATUS BYTES BYTE@FRAME` of each answer, then the reports.
answers : Frame.Input -> List(Str)
answers = |input| {
	mail = input.mail.fold(
		[],
		|l, a| {
			byte = if (a.len == 0) "" else input.mail.u32_at(a.at).to_str()
			l.append("${a.tag.to_str()}:${a.stamp.to_str()} ${a.status.to_str()} [${byte}]@${a.frame.to_str()}")
		},
	)
	input.reports.fold(
		mail,
		|l, r|
			match r {
				ServiceLost(p, why) => l.append("lost ${p.to_str()} ${why}")
				_ => l.append("another report")
			},
	)
}

step : Game.World, Frame.Input -> Game.World
step = |w, input| {
	turn =
		match input.turn {
			Vsync => "${input.frame.to_str()}"
			Arrival(n) => "${input.frame.to_str()}.${n.to_str()}"
		}
	lines = answers(input)
	log = if (lines.is_empty()) w.log else w.log.append("${turn}: ${Str.join_with(lines, ", ")}")
	sent = w.todo.fold(
		{ encoder: Encoder.new({}), stamp: w.stamp },
		|s, what| {
			port = if (what == 99) 99 else w.ports.get(0) ?? 98
			{ encoder: s.encoder.post(port, s.stamp + 1, [what.to_u8_wrap()]), stamp: s.stamp + 1 }
		},
	)
	{ ..w, log, stamp: sent.stamp, todo: [], commands: if (w.todo.is_empty()) [] else sent.encoder.bytes() }
}

out : Game.World -> Frame.Out
out = |w| { commands: w.commands, changed: 0, run: Continue, on_arrival: w.eager }
