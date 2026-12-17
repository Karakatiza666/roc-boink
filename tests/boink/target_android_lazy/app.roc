app [Model, main] {
	core: "../../../packages/core/main.roc",
	mobile: "../../../packages/mobile/main.roc",
	pf: platform "../../../platforms/android/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Rows

# WN8: Rows.roc is boink's module of Rows.boink for the Android target (run.sh gives
# `--target=android`): `{#each rows as r (r) lazy}` in a `list` (docs/TEMPLATES_DESIGN.md 5.13).
# The expects check the meaning on the test host, which has no layout: the rows at places
# [0, initial), moved by a `scroll`; the LazyColumn of the Android host has an item for each place.
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops

start : Model
start = { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), shown: { start: 0, end: 0, len: 0, pinned: Err(None) } }

# The mounted rows.
mounted : Str -> List(Str)
mounted = |html| html.split_on("<row><text>").drop_first(1).map(|p| p.split_on("<").first() ?? "")

expect {
	h = TestHost.start(view, start)
	mounted(h.html()) == ["r0", "r1", "r2", "r3"]
		and h.range("list") == Ok({ start: 0, end: 4, len: 100, pinned: Err(None) })
		and h.model().shown == { start: 0, end: 4, len: 100, pinned: Err(None) }
		and h.lawful()
}

expect {
	h = TestHost.start(view, start).scroll("list", 20, 3)
	mounted(h.html()) == ["r20", "r21", "r22"]
		and h.range("list") == Ok({ start: 20, end: 23, len: 100, pinned: Err(None) })
		and h.lawful()
}
