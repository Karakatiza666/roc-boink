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

# The twin of tests/macos/frame_tape for tests/android/frame_tape.steps, which replays the tape of that folder.
Model : Game.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "", at: "game", labels: ["turns", "heard"], ui_every_ns: 100000000 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Game.init!(args, ctx)

view : View(Model)
view = Game.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Game.ops

game_lens : Lens(Model, Game.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Game.World, Frame.Input -> Game.World
step = |g, input| { turns: g.turns + 1, heard: input.mail.told(g.heard, |all, text| all.append(text)) }

out : Game.World -> Frame.Out
out = |g| {
	commands: Encoder.new({}).mark("${g.turns.to_str()} ${Str.join_with(g.heard, "|")}").bytes(),
	changed: 3,
	run: Continue,
	on_arrival: Bool.False,
}
