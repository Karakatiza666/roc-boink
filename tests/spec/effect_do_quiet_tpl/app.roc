app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import DoQuiet

# The template app of tests/spec/specs/effect_do_quiet.scm (EF3b): the reply of a `do` is quiet.
Model : DoQuiet.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| DoQuiet.init!(flags, ctx)

view : View(Model)
view = DoQuiet.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = DoQuiet.ops
