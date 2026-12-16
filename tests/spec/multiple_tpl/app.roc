app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Multiple

# FM10: the template of tests/spec/specs/typed_multiple.scm (`select multiple` on `List(t)`).
Model : Multiple.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Multiple.init!(flags, ctx)

view : View(Model)
view = Multiple.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Multiple.ops
