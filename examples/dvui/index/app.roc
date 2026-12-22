app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Index

# Index holes (`{i}`) as a .boink template on the DVUI platform (IX1, docs/BOINK_WRITES.md
# 3.3): the each has the index mark, so the engine refreshes the index holes of the rows
# that shift, in the item and in an `{#await}` part.
Model : Index.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Index.init!(args, ctx)

view : View(Model)
view = Index.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Index.ops
