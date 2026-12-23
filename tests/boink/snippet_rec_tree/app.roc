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

# A recursive snippet (docs/RENDER_VALUE_DESIGN.md 12, RS2): a Roc function with no state, and
# the render from outside it a view value, keyed by its arguments and the model names it reads.
Model : RecTree.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| RecTree.init!(flags, ctx)

view : View(Model)
view = RecTree.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = RecTree.ops

start : Model
start = { tree: Tree.sample, title: "dir", clicks: 0 }

# The first render: the tree at each depth, from the data.
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<li class=\"top\">root (dir)<ul><li class=\"leaf\" data-depth=\"1\">a</li>") and html.contains("sub (dir)<ul><li class=\"leaf\" data-depth=\"2\">b</li></ul>")
}

# A write of a field that no function reads: the value is not built again (one DOM write).
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.writes() == 1 and h.html().contains("clicks 1")
}

# A write of `title`, which the function reads: a new view.
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("root (folder)") and h.html().contains("sub (folder)") and !h.html().contains("(dir)")
}

# A write of the argument: one level more.
expect {
	h = TestHost.start(view, start).fire(2, "")
	h.lawful() and h.html().contains("<li class=\"top\">top (dir)<ul><li class=\"\">root (dir)<ul><li class=\"leaf\" data-depth=\"2\">a")
}

# The op list: the value is one op 16 in the child form, with its place and its read set
# (`tree` and `title`), and the op shape of `Template.lower`.
expect {
	got = Template.ops_of(RecTree.ops(|_| Ctx.none({}), |_, _| {})).keep_if(|o| o.code == 16).map(|o| (o.n, o.a))
	got == [(0, "RecTree.boink:27:16")]
}

expect {
	cx = |_| Ctx.none({})
	data = |t| Template.ops_of(t).keep_if(|o| o.code != 7).map(|o| (o.code, o.n))
	data(RecTree.ops(cx, |_, _| {})) == data(Template.lower(view, cx))
}
