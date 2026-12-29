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
import Page

# The surface of the frame loop on a real layer, for tests/macos/present.steps (scripts/macos.sh gpu).
# The command list of a turn draws into it, and the host must show the picture: no task asks for it.
Model : Page.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "screen", at: "game", labels: [], ui_every_ns: 0 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

game_lens : Lens(Model, Page.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Page.World, Frame.Input -> Page.World
step = |w, input|
	input.reports.fold(
		w,
		|x, report|
			match report {
				CommandInvalid(_, text) => { ..x, fault: text }
				_ => { ..x, fault: "a report" }
			},
	)

out : Page.World -> Frame.Out
out = |w| {
	commands =
		match w.surface {
			[s] => if (w.draws) Encoder.new({}).begin_pass(Screen(s), Clear({ r: 1, g: 0, b: 0, a: 1 }), NoDepth).end_pass().bytes() else Encoder.new({}).mark("no picture").bytes()
			_ => []
		}
	{ commands, changed: 0, run: Continue, on_arrival: Bool.False }
}
