app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Keys

# roc check of the golden Keys.roc (tests/spec/derived_keys_tpl/Keys.boink, linked; DS1).
Model : Keys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Keys.init!(flags, ctx)

view : View(Model)
view = Keys.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Keys.ops
