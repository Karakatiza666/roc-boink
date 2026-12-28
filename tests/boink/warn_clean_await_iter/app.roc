app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Lines

# Compile check of the golden output: iterated `{#each}` whose source reads the value of an
# `{#await}` part (directly, through `{@const}`, a `{#match}` payload, a snippet parameter,
# `{:catch e}`, or an item of another such each), inside an `{#each}`, in the app's template
# and in a component. The values shown are checked by tests/spec/specs/await_iter.scm: the
# test host runs no task.
Model : Lines.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Lines.init!(flags, ctx)

view : View(Model)
view = Lines.view

ops = Lines.ops

start : Model
start = { groups: ["x", "y", "bad"], picked: "" }

expect {
	h = TestHost.start(view, start)
	h.awaits() == ["\"x\"", "\"y\"", "\"bad\"", "\"c\"", "\"c2\""] and h.lawful()
}
