app [Model, init!, view, ops] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Writers

# The writers of a task in a template (docs/BOINK_TASK_WRITES.md 3.2, step X2). Run with
# tests/e2e/writers_tpl_test.roc (scripts/boink-e2e.sh).
Model : Writers.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Writers.init!(flags, ctx)

view : View(Model)
view = Writers.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Writers.ops
