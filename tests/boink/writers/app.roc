app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Writers

# Compile check of the golden Writers.roc (step X2, docs/BOINK_TASK_WRITES.md 3.2): the
# wrappers of `ctx.at` type-check against the tasks' writer records, and a write outside a
# task's writers is a type error (the mutant of the X2 report). The writes themselves run
# in the browser test of examples/writers_tpl.
Model : Writers.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Writers.init!(flags, ctx)

view : View(Model)
view = Writers.view

start : Model
start = { query: "", retry: 0, hits: [], busy: Bool.False, error: "", feed: { items: [], progress: "" }, now: 0, items: [{ id: 1, n: 0, note: "" }], runs: 0 }

# The three task nodes are live, the first under its key.
expect {
	h = TestHost.start(view, start)
	h.count("task") == 3 and h.lawful()
}
