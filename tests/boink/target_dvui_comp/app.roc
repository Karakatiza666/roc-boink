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
import Board

# AW14: Board.roc and Tally.roc are boink's modules of Board.boink and Tally.boink for the
# DVUI target (run.sh): a component with no await, used at the root field `a` and in each
# item of `rows`. The expects check the writes and the render law; comp.txt counts the hole
# calls of each click on the DVUI host.
Model : Board.Model

start : Model
start = { a: { n: 0, k: 0 }, title: "t", other: 0, rows: [{ id: 1, c: { n: 0, k: 0 }, x: 0 }, { id: 2, c: { n: 0, k: 0 }, x: 0 }, { id: 3, c: { n: 0, k: 0 }, x: 0 }] }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Board.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Board.ops

# Each use writes its own state: the root use `a`, the item uses `rows[i].c`; in the
# `{#if}` branch too.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "button.inc", 0, "click", "")
	h2 = TestHost.fire_on(h1, "button.inc", 2, "click", "")
	h3 = TestHost.fire_on(h2, "button.both", 3, "click", "")
	h4 = TestHost.fire_on(h3, "button#title", 0, "click", "")
	# The branch handler of row 2's use (button.kb 1: the root use's is 0).
	h5 = TestHost.fire_on(h4, "button.kb", 1, "click", "")
	h1.model().a.n == 1
		and h1.lawful()
		and h2.model().rows.map(|r| r.c.n) == [0, 1, 0]
		and h2.lawful()
		and h3.model().rows.map(|r| r.c.n) == [0, 1, 10]
		and h3.model().rows.map(|r| r.c.k) == [0, 0, 1]
		and h3.model().a == { n: 1, k: 0 }
		and h3.lawful()
		and h4.model().title == "tx"
		and h4.lawful()
		and h5.model().rows.map(|r| r.c.k) == [0, 1, 1]
		and h5.model().a.k == 0
		and h5.lawful()
}
