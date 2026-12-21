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
import Mutual

# Two snippets that render each other (docs/RENDER_VALUE_DESIGN.md 12): one Roc function each; a
# snippet the cycle renders is a function too, and is expanded in place outside the cycle (RS5).
Model : Mutual.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Mutual.init!(flags, ctx)

view : View(Model)
view = Mutual.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mutual.ops

start : Model
start = { rows: [{ id: "a", n: 2 }, { id: "b", n: 1 }], mark: "*", other: 0 }

# The first render: each row's value, `label` as a function in the cycle and in place outside it.
expect {
	h = TestHost.start(view, start)
	h.lawful() and h.html() == "<main><button>other</button><button>mark</button><u>0</u><p><i title=\"even 2\"><u>2</u><b data-twice=\"2\"><u>1</u><s>0:2*</s><i title=\"even 0\"><u>0</u></i></b></i></p><p><i title=\"even 1\"><u>1</u><b data-twice=\"0\"><u>0</u><s>0:1*</s></b></i></p></main>"
}

# A write of a field that the cycle does not read: only the expanded `label` changes (one DOM write).
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.writes() == 1 and h.html().contains("<u>1</u><p>")
}

# A write of `mark`, which `odd` reads: the values of both rows are new.
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("<s>0:2+</s>") and h.html().contains("<s>0:1+</s>")
}

# A new row: its value is built from its item.
expect {
	h = TestHost.start(view, { ..start, rows: [{ id: "c", n: 0 }] })
	h.lawful() and h.html().contains("<p><i title=\"even 0\"><u>0</u></i></p>")
}

# The op list has the shape that `Template.lower` makes from the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Mutual.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
