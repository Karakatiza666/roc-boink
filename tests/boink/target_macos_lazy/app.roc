app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Rows

# WN2: Rows.roc is boink's module of Rows.boink for the macOS target (run.sh gives
# `--target=macos`): `{#each rows as r (r) lazy}` in a `list` (docs/TEMPLATES_DESIGN.md 5.13).
# The expects check the meaning on the test host, which has no layout: the rows at places
# [0, initial), moved by a `scroll`; the table of the macOS host has a row for each place (WN5).
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops

start : Model
start = { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect() }

# The mounted rows.
mounted : Str -> List(Str)
mounted = |html| html.split_on("<row><text>").drop_first(1).map(|p| p.split_on("<").first() ?? "")

expect {
	h = TestHost.start(view, start)
	mounted(h.html()).len() == 50
		and mounted(h.html()).first() == Ok("r0")
		and mounted(h.html()).last() == Ok("r49")
		and h.range("list") == Ok({ start: 0, end: 50, len: 100, pinned: Err(None) })
		and h.lawful()
}

expect {
	h = TestHost.start(view, start).scroll("list", 20, 3)
	mounted(h.html()) == ["r20", "r21", "r22"]
		and h.range("list") == Ok({ start: 20, end: 23, len: 100, pinned: Err(None) })
		and h.lawful()
}
