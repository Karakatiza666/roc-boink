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

# Recursive snippets whose nodes get the item of an `{#each}` around the render. Each level of a
# node reads and writes that item: `node` one each (text, `bind:`, a nested each, a component with a
# bind and a prop), `pair` two eaches and an index. The levels of a tree are `r`, `a` and `b`.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

group : Str -> { name : Str, n : U64, note : Str, tags : List({ t : Str, hits : U64 }) }
group = |name| { name, n: 0, note: "", tags: [{ t: "${name}1", hits: 0 }] }

start : Model
start = { tree: Tree.sample, groups: [group("p"), group("q")], outers: [{ name: "x", inner: [group("s"), group("t")] }, { name: "y", inner: [group("u")] }], boxes: [{ name: "v", rows: [{ name: "c", n: 0 }] }, { name: "w", rows: [{ name: "d", n: 0 }, { name: "e", n: 0 }] }], forest: [Tree.sample, Tree.other] }

import Tree

ns : Model -> List(U64)
ns = |m| m.groups.map(|g| g.n)

# Each node shows its own group.
expect {
	h = TestHost.start(view, start)
	h.html().contains("b:p:0") and h.html().contains("b:q:0") and h.html().contains("a-q1-0-q") and h.html().contains("b@q") and h.lawful()
}

# A click two levels down writes the group of the node.
expect {
	h = TestHost.start(view, start).fire_on("button.add", 5, "click", "")
	ns(h.model()) == [0, 1] and h.html().contains("r:q:1") and h.html().contains("r:p:0") and h.lawful()
}

# `bind:` of a field of the group, one level down.
expect {
	h = TestHost.start(view, start).fire_on("input", 4, "input", "hi")
	h.model().groups.map(|g| g.note) == ["", "hi"] and h.lawful()
}

# An each in a node over a list of the group.
expect {
	h = TestHost.start(view, start).fire_on("b", 5, "click", "")
	h.model().groups.map(|g| g.tags.map(|t| t.hits)) == [[0], [1]] and h.html().contains("b-q1-1-q") and h.html().contains("b-p1-0-p") and h.lawful()
}

# A component in a node that binds a field of the group.
expect {
	h = TestHost.start(view, start).fire_on("button.comp", 4, "click", "")
	h.model().groups.map(|g| g.note) == ["", "+"] and h.lawful()
}

# The groups move while the trees are open: a click goes to the group that is shown there.
expect {
	h = TestHost.start(view, start).fire_on("button.rev", 0, "click", "").fire_on("button.add", 5, "click", "")
	h.model().groups.map(|g| (g.name, g.n)) == [("q", 0), ("p", 1)] and h.lawful()
}

# A group goes while its tree is open: the other keeps its own.
expect {
	h = TestHost.start(view, start).fire_on("button.drop", 0, "click", "").fire_on("button.add", 2, "click", "")
	h.model().groups.map(|g| (g.name, g.n)) == [("q", 1)] and h.html().contains("b:q:1") and h.lawful()
}

# Two eaches around the render, and the index of the inner one.
expect {
	h = TestHost.start(view, start).fire_on("button.pair", 7, "click", "")
	h.model().outers.map(|o| o.inner.map(|g| g.n)) == [[0, 0], [10]] and h.html().contains("b:y:u:0:10") and h.html().contains("b:x:t:1:0") and h.lawful()
}

expect {
	h = TestHost.start(view, start).fire_on("button.pair", 5, "click", "")
	h.model().outers.map(|o| o.inner.map(|g| g.n)) == [[0, 10], [0]] and h.lawful()
}

# The same in a component that is used in an each, where the step of its eaches is not 0.
expect {
	h = TestHost.start(view, start).fire_on("button.box", 7, "click", "")
	h.model().boxes.map(|b| b.rows.map(|r| r.n)) == [[0], [0, 1]] and h.html().contains("w/b/e/1/1") and h.html().contains("w/r/d/0/0") and h.html().contains("eb") and h.lawful()
}

# The node of a render is the item of the each around it.
expect {
	h = TestHost.start(view, start).fire_on("button.leaf", 4, "click", "")
	h.model().forest.map(|t| t.name) == ["r", "s"] and h.html().contains("a!") and h.lawful()
}
