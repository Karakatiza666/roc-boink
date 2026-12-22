app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import WideReply

# Compile check of the golden WideReply.roc (scripts/boink-test.sh runs `roc check`).
Model : WideReply.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| WideReply.init!(flags, ctx)

view : View(Model)
view = WideReply.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = WideReply.ops
