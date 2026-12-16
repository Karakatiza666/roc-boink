app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import AwaitKeys

# roc check of the golden AwaitKeys.roc (tests/spec/await_keys_tpl/AwaitKeys.boink and Card.boink, linked; AK1).
Model : AwaitKeys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| AwaitKeys.init!(flags, ctx)

view : View(Model)
view = AwaitKeys.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = AwaitKeys.ops
