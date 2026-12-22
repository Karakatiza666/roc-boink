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
import Items

# AW9.3: Items.roc is boink's module of Items.boink for the DVUI target (run.sh): an await
# in each row of an `{#each}` whose task reads the row, and a nested one in its `{:then}`
# part. The expects mount the pending parts (the test host runs no task) and check the keys
# and the render law; items.txt runs the tasks, the settles and the hole calls on the DVUI
# host.
Model : Items.Model

start : Model
start = { rows: [{ id: 1, q: "a", n: 0 }, { id: 2, q: "b", n: 0 }, { id: 3, q: "c", n: 0 }], other: 0 }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Items.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Items.ops

# Three awaits, pending: the key of each is the item path its task reads (`row.q`).
expect {
	h = TestHost.start(view, start)
	h.awaits() == ["\"a\"", "\"b\"", "\"c\""] and h.lawful()
}

# A write of a field the task does not read (`n`) keeps every key; a write of `q` gives
# that row a new key; a drop takes its await away. (The test host refreshes every hole; the
# hole calls of each label are checked on the DVUI host, items.txt.)
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button.bump", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button.edit", 1, "click", "")
	h3 = TestHost.fire_on(h2, "button.drop", 0, "click", "")
	h1.awaits() == ["\"a\"", "\"b\"", "\"c\""]
		and h1.lawful()
		and h2.awaits() == ["\"a\"", "\"bx\"", "\"c\""]
		and h2.lawful()
		and h3.awaits() == ["\"bx\"", "\"c\""]
		and h3.lawful()
}
