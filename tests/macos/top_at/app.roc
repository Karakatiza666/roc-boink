app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import TopAt

# The macOS app of tests/spec/specs/top_at.scm (LD5, `ctx.top().at(..)`).
Model : TopAt.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| TopAt.init!(args, ctx)

view : View(Model)
view = TopAt.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = TopAt.ops
