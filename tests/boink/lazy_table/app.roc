app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Table

# Compile check of the golden Table.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): a lazy list in a table,
# `<div><table><tbody>{#each rows as row (row.id) lazy}...`. The rows are `tr`s in the `tbody`
# of the template: the host sizes its spacer rows (`tr`s in a table), and boink writes none.
Model : Table.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| start

view : View(Model)
view = Table.view

start : Model
start = { rows: (0.U64..<200).iter().map(|i| { id: i, name: "r${i.to_str()}" }).collect() }

# The ids of the mounted rows.
ids : TestHost(m) -> List(Str)
ids = |h| TestHost.html(h).split_on("<tr id=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? "")

# The default `initial` is 50 rows, between the `tbody` tags, with no spacer of boink's.
expect {
	h = TestHost.start(view, start)
	rows = ids(h)
	rows.len() == 50
		and rows.first() == Ok("r0")
		and rows.last() == Ok("r49")
		and h.html().contains("<tbody><tr id=\"r0\"><td>r0</td></tr>")
		and !h.html().contains("spacer")
		and h.range("#box") == Ok({ start: 0, end: 50, len: 200, pinned: Err(None) })
		and h.lawful()
}

# A scroll (a `scroll` step of a spec on a host with no layout): the places [120, 130).
expect {
	h = TestHost.start(view, start).scroll("#box", 120, 10)
	ids(h) == (120.U64..<130).iter().map(|i| "r${i.to_str()}").collect()
		and h.range("#box") == Ok({ start: 120, end: 130, len: 200, pinned: Err(None) })
		and h.lawful()
}

# A list shorter than `initial`, and no row.
expect {
	short = TestHost.start(view, { rows: start.rows.take_first(3) })
	none = TestHost.start(view, { rows: [] })
	ids(short) == ["r0", "r1", "r2"] and short.lawful() and ids(none) == [] and none.lawful()
}
