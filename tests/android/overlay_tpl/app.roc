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
import Hud

# Controls over the surface of a game, for the items overlay-* of tests/android/device.py. The game draws nothing and
# keeps what it saw of the fingers.
Model : Hud.Model

main = App.{ init!, view, ops, game: Frame.loop({ surface: "pic", at: "game", labels: [], ui_every_ns: 0 }, game_lens, step, out) }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Hud.init!(args, ctx)

view : View(Model)
view = Hud.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Hud.ops

game_lens : Lens(Model, Hud.World)
game_lens = Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) })

step : Hud.World, Frame.Input -> Hud.World
step = |w, input| {
	c = input.controls
	# Word 35 has the virtual buttons that are down, and `Hud.jump` is number 4.
	held = c.more_word(35) // 16 % 2 == 1
	# A short tap begins and ends in one frame.
	fingers = c.fold_touches(
		w.fingers,
		|l, t| {
			began = if (t.began) l.append("down") else l
			if (t.canceled) began.append("canceled") else if (t.ended) began.append("up") else began
		},
	)
	{ fingers: if (held and !w.held) fingers.append("jump") else if (w.held and !held) fingers.append("jumped") else fingers, held }
}

out : Hud.World -> Frame.Out
out = |_| { commands: [], changed: 0, run: Continue, on_arrival: Bool.False }
