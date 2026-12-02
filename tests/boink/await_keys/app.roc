app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import AwaitKeys

# roc check of the golden AwaitKeys.roc (tests/spec/await_keys_tpl/AwaitKeys.boink and Card.boink, linked; AK1).
Model : AwaitKeys.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| AwaitKeys.init!(flags, ctx)

view : View(Model)
view = AwaitKeys.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = AwaitKeys.ops
