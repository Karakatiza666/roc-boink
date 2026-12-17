app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Rows

# Compile check of the golden Rows.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): a lazy list with a selection,
# `{#each rows as row (row.id.to_str()) select={sel} lazy}`. The header hole gives the
# selected key (flag 2 of the options): a change of `sel` refreshes the old and the new
# selected row only, and a selected row that is not mounted costs nothing.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Rows.view

start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}" }).collect(), sel: "3" }

# The names of the mounted rows that have the class `on`.
picked : TestHost(m) -> List(Str)
picked = |h| TestHost.html(h).split_on("<p class=\"on\">").drop_first(1).map(|p| p.split_on("<").first() ?? "")

expect {
	h = TestHost.start(view, start)
	picked(h) == ["r3"] and h.range("#list") == Ok({ start: 0, end: 50, len: 100, pinned: Err(None) }) and h.lawful()
}

# A write of the selection moves the class: the new selected row has it, the old one has not.
expect {
	h = TestHost.fire_on(TestHost.start(view, start), "button", 0, "click", "")
	picked(h) == ["r7"] and h.model().sel == "7" and h.lawful()
}

# The selected row scrolls out: no row has the class; it comes back with the scroll.
expect {
	h1 = TestHost.start(view, { ..start, sel: "60" })
	h2 = h1.scroll("#list", 58, 5)
	h3 = h2.scroll("#list", 0, 5)
	picked(h1) == [] and picked(h2) == ["r60"] and picked(h3) == [] and h2.lawful() and h3.lawful()
}
