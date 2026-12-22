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
import Parent

# AW6.3d: Parent.roc and Child.roc are boink's modules of Parent.boink and Child.boink for
# the DVUI target (run.sh): a component with an `{#await}`, used at the root field `a` and in
# each item of `rows`. The expects mount the pending parts (the test host runs no task) and
# check the keys and the render law; comps.txt runs the tasks, the settles and the hole
# calls on the DVUI host.
Model : Parent.Model

start : Model
start = { a: { q: "a", n: 0 }, title: "t", other: 0, rows: [{ id: 1, c: { q: "r", n: 0 } }, { id: 2, c: { q: "s", n: 0 } }] }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Parent.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Parent.ops

# Each use has its own key: the prop `label` and the state field `q` its task reads.
expect {
	h = TestHost.start(view, start)
	h.awaits() == ["(\"one\", \"a\")", "(\"t\", \"r\")", "(\"t\", \"s\")"] and h.lawful()
}

# A write of `a.q` changes the key of use 1 only; a write of `title` the keys of the item
# uses only; a write the tasks do not read (`other`, a use's `n`) keeps every key; a drop
# takes its use's await away.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button#edit-a", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button#title", 0, "click", "")
	h3 = TestHost.fire_on(h2, "button#other", 0, "click", "")
	h4 = TestHost.fire_on(h3, "button.bump", 2, "click", "")
	h5 = TestHost.fire_on(h4, "button.drop", 0, "click", "")
	h1.awaits() == ["(\"one\", \"ax\")", "(\"t\", \"r\")", "(\"t\", \"s\")"]
		and h1.lawful()
		and h2.awaits() == ["(\"one\", \"ax\")", "(\"tx\", \"r\")", "(\"tx\", \"s\")"]
		and h2.lawful()
		and h3.awaits() == h2.awaits()
		and h3.lawful()
		and h4.awaits() == h2.awaits()
		and h4.model().rows.map(|r| r.c.n) == [0, 1]
		and h4.lawful()
		and h5.awaits() == ["(\"one\", \"ax\")", "(\"tx\", \"s\")"]
		and h5.lawful()
}
