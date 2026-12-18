app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# `{#await}` in an `{#each}` item whose task reads the item (docs/BOINK_TASK_WRITES.md
# "AW6.2 result"), and in the `{:then}` part of each row a nested one (AW9.2): each starts
# its own task, bound to the row at the start. Run with
# tests/e2e/rows_tpl_test.roc.
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
