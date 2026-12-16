app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	valid: "../../../packages/valid/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Focus

# MR3: the focus effect of a form (tests/blitz/forms_effect/focus.scm), one app on the web and Blitz hosts.
Model : Focus.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Focus.init!(flags, ctx)

view : View(Model)
view = Focus.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Focus.ops
