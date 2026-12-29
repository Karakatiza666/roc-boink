app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.Template
import core.View
import Game

# `Frame.tell!` on the Android engine (tests/android/frame_tell.steps). The loop is `Idle` after each turn, so
# a turn runs only when a text wakes it.
Model : Game.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "", at: "game", labels: ["turns", "heard"], ui_every_ns: 0 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Game.init!(args, ctx)

view : View(Model)
view = Game.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Game.ops

game_lens : Lens(Model, Game.World)
game_lens = Lens.new(|m| m.game, |m, f| { game: f(m.game) })

step : Game.World, Frame.Input -> Game.World
step = |g, input| { turns: g.turns + 1, heard: input.mail.told(g.heard, |all, text| all.append(text)) }

out : Game.World -> Frame.Out
out = |_| { commands: [], changed: 3, run: Idle, on_arrival: Bool.False }
