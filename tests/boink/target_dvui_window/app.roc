app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lift
import core.TestHost
import Rows

# LW5: Rows.roc is boink's module of Rows.boink for the DVUI target (the platform line):
# `{#each rows as row (row.id) window={win}}` in a `scroll` is a plain keyed each (run.sh
# also compares it with the output of the same template without `window=`). The expects:
# every row is mounted (the host culls the walk, not the engine), no spacer, an item write,
# and nothing writes the window.
Model : Rows.Model

start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}", n: 0 }).collect(), win: Lift.window(24, 400) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Rows.view

# The rows of a render, in order.
mounted : Str -> List(Str)
mounted = |html| html.split_on("class=\"row\"").drop_first(1).map(|p| (p.split_on(">").drop_first(1).first() ?? "").split_on("<").first() ?? "")

expect {
	h0 = TestHost.start(view, start)
	rows = mounted(h0.html())
	rows.len() == 100
		and rows.first() == Ok("r0: 0")
		and rows.last() == Ok("r99: 0")
		and h0.lawful()
		and !(h0.html().contains("spacer"))
		and !(h0.html().contains("px"))
}

# An item write in place; the window keeps its value from `init!`.
expect {
	h1 = TestHost.fire_on(TestHost.start(view, start), "button", 50, "click", "")
	mounted(h1.html()).get(50) == Ok("r50: 1")
		and h1.model().rows.get(50).map_ok(|r| r.n) == Ok(1)
		and h1.model().win == start.win
		and h1.lawful()
}
