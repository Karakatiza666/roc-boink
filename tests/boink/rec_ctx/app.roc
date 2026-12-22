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
import Later
import Tree

# A `Ctx` handler in a recursive body (docs/STATEFUL_RECURSION_DESIGN.md G5): its `Ctx` is the node's.
Model : Later.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Later.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Later.ops

start : Model
start = { tree: Tree.sample, clicks: 0 }

# The handlers in document order: 0 `root`, 1 `a`, 2 `b`, 3 `c`.
# The first render: three levels. The pure handlers in document order: 0 `root`, 1 `a`, 2 `b`, 3 `c`
# (`fire` runs the pure ones; a `Ctx` handler needs a host, so its reply is checked by the compile:
# `t` in `after!` has the node type).
expect {
	h = TestHost.start(view, start)
	h2 = h.fire(3, "")
	h.lawful() and h.html().contains("<button>c</button>") and h2.html().contains("<p>1</p>")
}

# The op list: the op shape of `Template.lower` of the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Later.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
