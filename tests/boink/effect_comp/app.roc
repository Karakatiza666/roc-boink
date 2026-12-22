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
import Page

# Compile check of the goldens Page.roc and Look.roc (EF4, docs/EFFECT_DESIGN.md 7): effects
# in a component, used at a root field and in each item. The test host runs no task; the tasks
# and their writes after a reorder run in tests/spec/specs/effect_comp.scm.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

start : Model
start = { rows: [{ id: 1, value: "a", state: "", tags: [{ id: 1, q: "x", a: "" }], count: 0 }, { id: 2, value: "b", state: "", tags: [], count: 0 }], base: "/u", top: { id: 0, value: "t", state: "", tags: [], count: 0 } }

expect {
	h = TestHost.start(view, start)
	h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("button.rev", 0, "click", "")
	h.lawful() and h.model().rows.map(|r| r.id) == [2, 1]
}

# The op list boink emits is the one `Template.lower` makes from the view.
shape : Template(Model) -> List(Str)
shape = |t| Template.ops_of(t).keep_if(|o| !(o.code == 7)).map(|o| "${o.code.to_str()} ${o.n.to_str()} ${o.a}")

expect {
	cx = |_| Ctx.none({})
	shape(Page.ops(cx, |_, _| {})) == shape(Template.lower(view, cx))
}
