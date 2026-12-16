app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Parent

# roc check of the goldens Parent.roc and Panel.roc: a `{#match}` in a component, at its root
# and in its items (JF5), and expects on the test host.
Model : Parent.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Parent.ops

start : Model
start = { panel: { status: Waiting, items: [{ id: 1, st: On("x") }, { id: 2, st: Off }] }, name: "T" }

expect {
	h = TestHost.start(view, start)
	h.html().contains("<p>wait</p>") and h.html().contains("<li><b>x</b></li><li><s>off</s></li>") and h.lawful()
}

# A case change in the component mounts the new case with its payload.
expect {
	h = TestHost.start(view, start).fire_on("button", 0, "click", "")
	h.html().contains("<p>go</p>") and h.lawful()
}
