app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Picks

# Compile check of the golden Picks.roc (AW10, docs/BOINK_TASK_WRITES.md "AW10 result"): in
# an `{#each}` over the value of a `{:then}` part, holes that read two fields of the item
# (`{h.name}`, `{h.id}`, `h.id == picked`) type-check, and the test host mounts the pending
# part with its key.
Model : Picks.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Picks.init!(flags, ctx)

view : View(Model)
view = Picks.view

start : Model
start = { q: "x", picked: 0 }

expect {
	h = TestHost.start(view, start)
	h.awaits() == ["\"x\""] and h.lawful()
}
