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
import Outer
import Tree

# A body that reads a field outside the part (docs/STATEFUL_RECURSION_DESIGN.md G4, REC7).
Model : Outer.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Outer.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Outer.ops

start : Model
start = { tree: Tree.sample, selected: 0 }

# The handlers in document order: 0 `root`, 1 `a`, 2 `b`, 3 `c`.
# A select at level 2 marks `c`; a select at level 0 then moves the mark to `root`.
expect {
	h = TestHost.start(view, start).fire(3, "")
	h2 = h.fire(0, "")
	h.lawful() and h.html().contains("<li class=\"selected\"><button>c</button>") and h2.lawful() and h2.html().contains("<li class=\"selected\"><button>root</button>") and !h2.html().contains("<li class=\"selected\"><button>c</button>")
}

# The op list: the op shape of `Template.lower` of the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Outer.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
