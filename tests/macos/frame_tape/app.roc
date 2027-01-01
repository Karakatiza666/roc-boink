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

# A frame loop with tasks that follow it: tests/macos/frame-when.steps plays it, and
# frame-tape.steps replays turns.tape (make.py). The command list names the turns and the texts heard,
# so the hash of a list says whether a turn had the input of the tape.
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
