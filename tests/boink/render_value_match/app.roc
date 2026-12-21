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
import Shapes

# The view value in a `{:case}` and in a snippet body (docs/RENDER_VALUE_DESIGN.md 5.3, G4).
Model : Shapes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Shapes.init!(flags, ctx)

view : View(Model)
view = Shapes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Shapes.ops

start : Model
start = { shape: Circle(3), other: 0 }

expect {
	h = TestHost.start(view, start)
	h.lawful() and h.html().contains("<i class=\"circle\">3</i>") and h.html().contains("<span><i class=\"badge\">0</i></span><span><i class=\"badge\">7</i></span>")
}

# A new payload in the same case: a new view.
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("<i class=\"circle\">5</i>")
}

# Another case.
expect {
	h = TestHost.start(view, start).fire(2, "")
	h.lawful() and h.html().contains("<div><i class=\"square\">2</i></div>")
}

# A write of `other`: its text, and the badge that reads it, are new; the case's value and the
# constant badge build nothing.
expect {
	h0 = TestHost.start(view, start)
	h = h0.fire(0, "")
	h.lawful() and h.html().contains("<span><i class=\"badge\">1</i></span><span><i class=\"badge\">7</i></span>") and h.html().contains("<i class=\"circle\">3</i>")
}

# The op list boink emits has the shape that `Template.lower` makes from the view (label ops
# and the sets of `b` left out).
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Shapes.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
