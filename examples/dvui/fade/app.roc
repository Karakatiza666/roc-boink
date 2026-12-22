app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Fade

# A fade-in and a leave as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md).
# `boink build` compiles Fade.boink to Fade.roc in a staged copy (.boink/), then builds the
# app. `in:` and `out:` lower to `dvui.Tween` calls, static attributes that the host plays.
Model : Fade.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Fade.init!(args, ctx)

view : View(Model)
view = Fade.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Fade.ops
