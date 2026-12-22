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
import Tree

# Two snippets that render each other (docs/STATEFUL_RECURSION_DESIGN.md G3): `even` takes two
# env entries a level, `odd` one, so the node of a level comes from steps of two sizes.
Model : Mutual.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Mutual.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Mutual.ops

start : Model
start = { tree: Tree.sample, depth: 5 }

# The first render: `root` (even, level 5) and `c` (odd, level 7, a kid of a kid of `root`).
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<button>root 5</button>") and html.contains("<button>c 7</button>") and !html.contains("<button>a")
}

# The handlers in document order: 0 `root`, 1 `c`. A write at the odd level (`c`) reaches `c` only.
expect {
	h = TestHost.start(view, start).fire(1, "")
	m = h.model()
	h.lawful() and m.tree == { ..Tree.sample, kids: [Tree.leaf(2, "a"), { ..Tree.leaf(3, "b"), kids: [{ ..Tree.leaf(4, "c"), open: Bool.False }] }] }
}

# A write at the even level closes `root`: no level below it.
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and !h.html().contains("<button>c 7</button>")
}

# The op list: the op shape of `Template.lower` of the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Mutual.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
