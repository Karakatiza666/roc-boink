app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Retry

# The loads of docs/LOAD_DESIGN.md 3.4 on the real clock of the browser: a failed part that is
# slow to render, and a body that refuses its input. Run with tests/e2e/loads_retry_test.roc.
Model : Retry.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Retry.init!(flags, ctx)

view : View(Model)
view = Retry.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Retry.ops
