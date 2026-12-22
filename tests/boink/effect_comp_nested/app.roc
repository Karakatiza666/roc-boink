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

# Compile check of the goldens Page.roc, Mid.roc, In.roc and Items.roc (EF4b,
# docs/EFFECT_DESIGN.md 7.1 and 7.2): a use of a component whose inner component has an
# effect, and an effect in slot content whose key reads the slot argument. The test host runs
# no task.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

start : Model
start = { x: "", base: "/u", rows: [{ id: 1, t: "" }, { id: 2, t: "" }], note: "", list: [{ id: 1, name: "a" }] }

expect {
	h = TestHost.start(view, start)
	h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("button.rev", 0, "click", "")
	h.lawful() and h.model().rows.map(|r| r.id) == [2, 1]
}

expect {
	h = TestHost.start(view, start).fire_on("button.ren", 0, "click", "")
	h.lawful() and h.model().list.map(|i| i.name) == ["a!"]
}

# The op list boink emits is the one `Template.lower` makes from the view.
shape : Template(Model) -> List(Str)
shape = |t| Template.ops_of(t).keep_if(|o| !(o.code == 7)).map(|o| "${o.code.to_str()} ${o.n.to_str()} ${o.a}")

expect {
	cx = |_| Ctx.none({})
	shape(Page.ops(cx, |_, _| {})) == shape(Template.lower(view, cx))
}
