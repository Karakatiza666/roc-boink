app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Titles

# Compile check of the golden Titles.roc (RT10): the title nodes of the root, of a block and of
# the two parts of an await. The test host keeps one title subscription for each mounted node.
Model : Titles.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Titles.init!(flags, ctx)

view : View(Model)
view = Titles.view

start : Model
start = { open: 2, detail: Bool.False, id: 1 }

# The root title and the title of the pending part; the title of the block is not mounted.
expect TestHost.start(view, start).count("title") == 2

# A write that shows the block mounts its title.
expect TestHost.start(view, start).write(|m| { ..m, detail: Bool.True }).count("title") == 3
