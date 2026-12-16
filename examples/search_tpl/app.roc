app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Search

# `{#await}` in a template (docs/BOINK_TASK_WRITES.md 4.1, step AW3): a search with a
# pending part, the part of its result and the part of its error, with a retry. Run with
# tests/e2e/search_tpl_test.roc.
Model : Search.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Search.init!(flags, ctx)

view : View(Model)
view = Search.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Search.ops
