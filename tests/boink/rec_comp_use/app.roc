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
import Tree

# Another component used in a body of a recursive part (docs/STATEFUL_RECURSION_DESIGN.md REC5):
# in a recursive snippet (`#snip`) and in a component that uses itself (`#comp`). At each level
# its bind, its prop and its own each read the node of that level, and its write reaches it.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

start : Model
start = { tree: Tree.sample, other: Tree.sample }

# The tree with the name of the node `id` given a "!" (the write of `Mark`).
marked : Tree, U64 -> Tree
marked = |t, id| {
	n = if (t.id == id) Str.concat(t.name, "!") else t.name
	{ ..t, name: n, kids: t.kids.map(|k| marked(k, id)) }
}

# The handlers in document order. `#snip`: two for each node (toggle, mark), `root`, `a`, `b`,
# `c`, `d` (0 to 9). `#comp`: the root's two (10, 11), then for each kid the mark of the edge,
# then its two: `a` 12 to 14, `b` 15 to 17, `c` 18 to 20, `d` 21 to 23.

# The first render: each use shows the name of its own node, at depths 0 to 3.
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<i>root</i><b>root</b><b>x</b>") and html.contains("<i>c</i><b>c</b><b>x</b>") and html.contains("<i>d</i><b>d</b><b>x</b>") and html.contains("<i>d</i><b>d</b><b>z</b>") and html.contains("<i>d</i><b>d</b><b>y</b>") and html.contains("<i>a</i><b>a</b><b>y</b>")
}

# A write through the bind at depth 3 of the snippet: node `d`, not the root.
expect {
	h = TestHost.start(view, start).fire(9, "")
	h.lawful() and h.model() == { ..start, tree: marked(Tree.sample, 5) } and h.html().contains("<i>d!</i><b>d!</b><b>x</b>")
}

# A write through the bind at depth 2 of the snippet: node `c`.
expect {
	h = TestHost.start(view, start).fire(7, "")
	h.lawful() and h.model() == { ..start, tree: marked(Tree.sample, 4) }
}

# The component: the mark of `d` at its own level (depth 3) and the mark of the edge of `c` (the kid `d`).
expect {
	m1 = TestHost.start(view, start).fire(23, "").model()
	m2 = TestHost.start(view, start).fire(21, "").model()
	m1 == { ..start, other: marked(Tree.sample, 5) } and m2 == m1
}

# The component: the mark of `c` at depth 2 writes `c`.
expect {
	h = TestHost.start(view, start).fire(20, "")
	h.lawful() and h.model() == { ..start, other: marked(Tree.sample, 4) } and h.html().contains("<i>c!</i><b>c!</b><b>z</b>")
}

# The op list: the op shape of `Template.lower` of the view.
expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(Page.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
