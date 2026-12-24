app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.Frame
import core.Lens
import Panel

# The frame loop on the DVUI platform (tests/spec/specs/gpu_frame.scm).
Model : Panel.Model

main = App.{ init!, view, ops, game }

game : Frame.Loop(Model)
game = Frame.loop(
	{ surface: "pic", at: "game", labels: [], ui_every_ns: 0 },
	Lens.new(|m| m.game, |m, f| { ..m, game: f(m.game) }),
	Panel.step,
	Panel.out,
)

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Panel.init!(args, ctx)

view : View(Model)
view = Panel.view

# The view as template ops: the release flavor of the DVUI platform takes them.
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Panel.ops
