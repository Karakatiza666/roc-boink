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

# R4b: the labeled refresh of the frame loop on the Android engine (tests/android/frame_write.steps).
# `slow` changes at every fourth turn and `items` gets one item at every tenth; `changed` names
# what a turn wrote, and at most one refresh in 100 ms shows it. `quiet` has no label, so no
# refresh of the loop shows it. The loop is `Idle` at `stop_at`.
Model : Game.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "", at: "game", labels: ["turns", "slow", "items"], ui_every_ns: 100000000 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Game.init!(args, ctx)

view : View(Model)
view = Game.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Game.ops

game_lens : Lens(Model, Game.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Game.World, Frame.Input -> Game.World
step = |g, _input| {
	turns = g.turns + 1
	slow = turns // 4
	grew = turns % 10 == 0
	slow_bit = if (slow != g.slow) 2 else 0
	items_bit = if (grew) 4 else 0
	{ ..g, turns, slow, quiet: turns, items: if (grew) g.items.append(turns) else g.items, changed: 1 + slow_bit + items_bit }
}

out : Game.World -> Frame.Out
out = |g| { commands: [], changed: g.changed, run: if (g.turns >= g.stop_at) Idle else Continue, on_arrival: Bool.False }
