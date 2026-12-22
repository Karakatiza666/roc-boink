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
import Rows

# WN2: Rows.roc is boink's module of Rows.boink for the DVUI target (the platform line):
# `{#each rows as row (row.id) lazy={{ initial: 30 }}}` in a `scroll` (docs/TEMPLATES_DESIGN.md
# 5.13). The expects check the meaning on the test host, which has no layout: the rows at
# places [0, initial), an item write, and a `scroll` that moves the places. The DVUI host
# (cull.zig, WN6) mounts the rows in view of the `scroll`.
Model : Rows.Model

start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}", n: 0 }).collect() }

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops

# The rows of a render, in order.
mounted : Str -> List(Str)
mounted = |html| html.split_on("class=\"row\"").drop_first(1).map(|p| (p.split_on(">").drop_first(1).first() ?? "").split_on("<").first() ?? "")

expect {
	h0 = TestHost.start(view, start)
	rows = mounted(h0.html())
	rows.len() == 30
		and rows.first() == Ok("r0: 0")
		and rows.last() == Ok("r29: 0")
		and h0.range("#list") == Ok({ start: 0, end: 30, len: 100, pinned: Err(None) })
		and h0.lawful()
		and !(h0.html().contains("spacer"))
}

# An item write in place, at the index in the list; a scroll moves the places.
expect {
	h1 = TestHost.fire_on(TestHost.start(view, start), "button", 20, "click", "")
	h2 = h1.scroll("#list", 60, 4)
	mounted(h1.html()).get(20) == Ok("r20: 1")
		and h1.model().rows.get(20).map_ok(|r| r.n) == Ok(1)
		and h1.lawful()
		and mounted(h2.html()) == ["r60: 0", "r61: 0", "r62: 0", "r63: 0"]
		and h2.lawful()
}
