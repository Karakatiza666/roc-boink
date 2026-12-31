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

# Controls over the picture of a game, for tests/macos/over.steps (scripts/macos.sh gpu). The game counts the
# presses of the primary button that are on it, and keeps the virtual buttons that it saw.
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
step = |w, input| {
	presses = if (input.controls.button_pressed(Primary)) w.presses + 1 else w.presses
	{ ..w, presses, jumps: if (input.controls.more_word(36) // 8 % 2 == 1) w.jumps + 1 else w.jumps }
}

out : Page.World -> Frame.Out
out = |w| {
	commands =
		match w.surface {
			[s] => Encoder.new({}).begin_pass(Screen(s), Clear({ r: 1, g: 0, b: 0, a: 1 }), NoDepth).end_pass().bytes()
			_ => []
		}
	{ commands, changed: 0, run: Continue, on_arrival: Bool.False }
}
