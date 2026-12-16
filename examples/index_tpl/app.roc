app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Index

# Index holes (`{i}`) in an `{#each}` item and in an `{#await}` part, and an item task whose
# key reads the index (IX1, docs/BOINK_WRITES.md 3.3): the each has the index mark, so the
# engine refreshes the index holes of the rows that shift. Run with
# tests/e2e/index_tpl_test.roc.
Model : Index.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Index.init!(flags, ctx)

view : View(Model)
view = Index.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Index.ops
