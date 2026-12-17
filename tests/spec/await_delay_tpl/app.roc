app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Delay

# The web and Blitz twin of tests/spec/specs/await_delay.scm (RT14): `{#await}` `delay={150}`.
Model : Delay.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Delay.init!(flags, ctx)

view : View(Model)
view = Delay.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Delay.ops
