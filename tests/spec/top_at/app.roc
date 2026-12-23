app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import TopAt

# The template app of tests/spec/specs/top_at.scm (LD5, `ctx.top().at(..)`).
Model : TopAt.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| TopAt.init!(flags, ctx)

view : View(Model)
view = TopAt.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = TopAt.ops
