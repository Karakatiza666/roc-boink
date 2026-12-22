app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import RecTree
import Tree

# T1: RecTree.roc is boink's module of RecTree.boink for the DVUI target (run.sh): the site is a
# `Switch` whose branch gives the view of the next level. The expects check the writes and the
# render law; rec.txt counts the hole calls of each step on the DVUI host.
Model : RecTree.Model

start : Model
start = { tree: Tree.sample, next: 100 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = RecTree.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = RecTree.ops

# A toggle of `b` (id 3) closes `b` only, then an add at `c` (id 4) after it opens again.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button#t3", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button#t3", 0, "click", "")
	h3 = TestHost.fire_on(h2, "button#a4", 0, "click", "")
	at_b = |x| { ..Tree.sample, kids: [Tree.leaf(2, "a"), x] }
	b = { ..Tree.leaf(3, "b"), kids: [Tree.leaf(4, "c")] }
	h0.lawful()
		and h1.model().tree == at_b({ ..b, open: Bool.False })
		and h1.lawful()
		and h2.model().tree == Tree.sample
		and h2.lawful()
		and h3.model().tree == at_b({ ..b, kids: [{ ..Tree.leaf(4, "c"), kids: [Tree.leaf(100, "new")] }] })
		and h3.model().next == 101
		and h3.lawful()
}

# The cap: 64 levels of the chain show, and no more; the DVUI cap element is an empty group.
expect {
	h = TestHost.fire_on(TestHost.start(view, start), "button#deep", 0, "click", "")
	html = h.html()
	h.lawful() and html.contains("id=\"t64\"") and !html.contains("id=\"t65\"") and html.contains("</row><column></column>")
}

# The component `Mark` at each level reads and writes the node of its level (SR5B): its prop and its
# own each show `c` at level 2, and its write at level 2 renames `c`, not the root.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button#m4", 0, "click", "")
	html = h0.html()
	c = Tree.leaf(4, "c!")
	h0.lawful()
		and html.contains("id=\"g4c\"")
		and html.contains("id=\"g4x\"")
		and html.contains("id=\"g1root\"")
		and h1.model().tree == { ..Tree.sample, kids: [Tree.leaf(2, "a"), { ..Tree.leaf(3, "b"), kids: [c] }] }
		and h1.lawful()
}
