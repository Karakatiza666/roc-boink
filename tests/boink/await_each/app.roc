app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Hits

# Compile check of the golden Hits.roc (step AW6.4, docs/BOINK_TASK_WRITES.md "AW6.4
# result"): an `{#each}` over the value of a `{:then}` part type-checks (the item accessor
# reads the value, a parameter of the part's tables), and the test host mounts the pending
# part with its key. The settle and the hole calls run in the browser test of
# examples/search_tpl.
Model : Hits.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Hits.init!(flags, ctx)

view : View(Model)
view = Hits.view

start : Model
start = { q: "x", picked: 0, count: 0 }

expect {
	h = TestHost.start(view, start)
	h.awaits() == ["\"x\""] and h.lawful()
}
