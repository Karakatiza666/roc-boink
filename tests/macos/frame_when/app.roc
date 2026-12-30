app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.Ctx
import core.Frame
import core.Lens
import core.Template
import core.View
import Game

# A frame loop with tasks that follow it (tests/macos/frame-when.steps).
Model : Game.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "", at: "game", labels: ["turns"], ui_every_ns: 100000000 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Game.init!(args, ctx)

view : View(Model)
view = Game.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Game.ops

game_lens : Lens(Model, Game.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Game.World, Frame.Input -> Game.World
step = |g, _input| { turns: g.turns + 1 }

out : Game.World -> Frame.Out
out = |_g| { commands: [], changed: 1, run: Continue, on_arrival: Bool.False }
