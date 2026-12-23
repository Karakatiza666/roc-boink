app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import P

# The private alias `Card.Tone` also stands in the accessors of the bind: one report.
Model : P.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 1, t: Red }

view : View(Model)
view = P.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = P.ops
