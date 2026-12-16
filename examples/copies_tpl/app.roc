app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Copies

# A Ctx item handler appends in place (tests/e2e/copies_test.roc).
Model : Copies.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Copies.init!(args, ctx)

view : View(Model)
view = Copies.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Copies.ops
