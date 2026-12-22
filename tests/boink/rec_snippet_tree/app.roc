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
import RecTree
import Tree

# A recursive part with state (docs/STATEFUL_RECURSION_DESIGN.md 5.1, G1): each level reads
# and writes its node, found from the env entries of the levels above it.
Model : RecTree.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = RecTree.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = RecTree.ops

start : Model
start = { tree: Tree.sample, clicks: 0 }

# The handlers in document order: root (0 toggle, 1 add, 2 click), then each kid: 3 drop `a`,
# 4 to 6 of `a`, 7 drop `b`, 8 to 10 of `b`, 11 drop `c`, 12 to 14 of `c`.

# The first render: three levels.
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<button>root</button>") and html.contains("<button>a</button>") and html.contains("<button>c</button>")
}

# A toggle at level 1 (`b`) closes `b` only.
expect {
	h = TestHost.start(view, start).fire(8, "")
	html = h.html()
	h.lawful() and !html.contains("<button>c</button>") and html.contains("<button>a</button>") and html.contains("<button>b</button>")
}

# A kid added at level 2 (`c`): a fourth level.
expect {
	h = TestHost.start(view, start).fire(13, "")
	h.lawful() and h.html().contains("<button>new</button>")
}

# A drop at level 1 (`a` from the root's kids).
expect {
	h = TestHost.start(view, start).fire(3, "")
	h.lawful() and !h.html().contains("<button>a</button>") and h.html().contains("<button>c</button>")
}

# A write of a field outside the part from level 2.
expect {
	h = TestHost.start(view, start).fire(14, "")
	h.lawful() and h.html().contains("<p>1</p>")
}

# Two writes at two levels: the model holds both.
expect {
	h = TestHost.start(view, start).fire(12, "").fire(0, "")
	h.lawful() and !h.html().contains("<button>a</button>")
}

# The writes at level 2 reach `c` and nothing above it: the model after a toggle and an add.
expect {
	c = Tree.leaf(4, "c")
	at_c = |x| { ..Tree.sample, kids: [Tree.leaf(2, "a"), { ..Tree.leaf(3, "b"), kids: [x] }] }
	toggled = TestHost.start(view, start).fire(12, "").model()
	added = TestHost.start(view, start).fire(13, "").model()
	toggled.tree == at_c({ ..c, open: Bool.False }) and added.tree == at_c({ ..c, kids: [Tree.leaf(40, "new")] })
}

# The op list: the op shape of `Template.lower` of the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(RecTree.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
