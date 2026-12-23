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

# The view value in slot content (docs/RENDER_VALUE_DESIGN.md 5.3, G5): its op is in the
# content's op list; in a slot with an argument it reads the argument.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

start : Model
start = { items: [{ id: 1, name: "a" }], title: "T", other: 0 }

expect {
	h = TestHost.start(view, start)
	h.lawful() and h.html().contains("<em><b>T</b></em>") and h.html().contains("<li><b>a</b></li>")
}

expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("<em><b>U</b></em>")
}

expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.writes() == 1
}

# The op list has the two values (op 16, `n` 0), each with its place.
expect {
	got = Template.ops_of(Page.ops(|_| Ctx.none({}), |_, _| {})).keep_if(|o| o.code == 16).map(|o| (o.n, o.a))
	got == [(0, "Page.boink:20:23"), (0, "Page.boink:21:48")]
}
