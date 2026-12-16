app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Hidden

# roc check of the golden Hidden.roc (tests/spec/read_sets_hidden_tpl/Hidden.boink, linked; LX2).
Model : Hidden.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Hidden.init!(flags, ctx)

view : View(Model)
view = Hidden.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Hidden.ops
