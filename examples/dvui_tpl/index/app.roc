app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Index

# Index holes (`{i}`) as a .boink template on the DVUI platform (IX1, docs/BOINK_WRITES.md
# 3.3): the each has the index mark, so the engine refreshes the index holes of the rows
# that shift, in the item and in an `{#await}` part.
Model : Index.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Index.init!(args, ctx)

view : View(Model)
view = Index.view
