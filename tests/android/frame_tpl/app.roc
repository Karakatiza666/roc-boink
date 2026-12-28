app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Encoder
import core.Frame
import core.Lens
import core.Template
import core.View
import Game

# The frame loop of `main.game` on the Android platform: the world of tests/macos/frame, for
# tests/android/frame.steps (the recording sink) and frame-gpu.steps (android-gpu-test), and an
# APK for a device check. Each vsync turn with a buffer sends one doubling dispatch and a read,
# and asks for the arrival turn that takes the answer.
Model : Game.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "pic", at: "game", labels: [], ui_every_ns: 0 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Game.init!(args, ctx)

view : View(Model)
view = Game.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Game.ops

game_lens : Lens(Model, Game.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Game.World, Frame.Input -> Game.World
step = |world, input| {
	turned =
		match input.turn {
			Vsync => { ..world, vsyncs: world.vsyncs + 1 }
			Arrival(_) => { ..world, arrivals: world.arrivals + 1 }
		}
	sized = { ..turned, size: "${input.surface.width.to_str()}x${input.surface.height.to_str()}" }
	reported = input.reports.fold(
		sized,
		|w, report|
			match report {
				Unsupported(_) => { ..w, report: "unsupported" }
				CommandInvalid(_, text) => { ..w, report: "invalid ${text}" }
				_ => { ..w, report: "other" }
			},
	)
	answered = input.readbacks.fold(
		reported,
		|w, a| {
			var $words = []
			var $i = 0.U64
			while $i + 4 <= a.len.to_u64() {
				$words = $words.append(input.readbacks.u32_at(a.at + $i).to_str())
				$i = $i + 4
			}
			{ ..w, reads: w.reads + 1, waiting: Bool.False, last: "${a.status.to_str()}:${Str.join_with($words, ",")}" }
		},
	)
	send = input.turn == Vsync and !answered.waiting and !answered.paused and (answered.mark or !answered.buffers.is_empty())
	{ ..answered, send, waiting: answered.waiting or (send and !answered.buffers.is_empty()) }
}

out : Game.World -> Frame.Out
out = |world| {
	commands =
		if (!world.send) {
			[]
		} else {
			match (world.buffers.first(), world.pipes.first()) {
				(Ok(b), Ok(p)) => Encoder.new({}).dispatch(p, 4, 1).bind(b.id).read_buffer(b, 0, 16, { tag: 1, stamp: world.vsyncs }).bytes()
				_ => Encoder.new({}).mark("frame").time_sections({ tag: 2, stamp: 0 }).bytes()
			}
		}
	{ commands, changed: 0, run: if (world.paused) Idle else Continue, on_arrival: world.waiting }
}
