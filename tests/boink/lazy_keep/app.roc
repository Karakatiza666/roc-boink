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
# (scripts/boink-test.sh runs `roc check` and `roc test`): a lazy list over the kept items,
# `{#each rows.keep_if(|r| r.n >= lo) as row (row.id) lazy={{ initial: 10 }}}`
# (docs/TEMPLATES_DESIGN.md 5.12, 5.13). A place counts kept rows only; a row's env entry is its
# index in the source list.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

# Row i has n = i % 4, so `lo` 1 keeps 75 rows (not 0, 4, 8, ...), `lo` 2 keeps 50, `lo` 3 keeps 25.
start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}", n: (i % 4).to_i64_wrap() }).collect(), lo: 0 }

more : TestHost(Model) -> TestHost(Model)
more = |h| TestHost.fire_on(h, "button.lo", 0, "click", "")

# The ids of the mounted rows.
ids : TestHost(m) -> Str
ids = |h| Str.join_with(TestHost.html(h).split_on("<p id=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

# All rows kept at the start: the first 10. A filter change (`lo` 1, 75 kept rows) keeps the
# places: the first 10 kept rows. A scroll to kept place 18: source rows 25 to 34 without 28 and 32.
expect {
	h0 = TestHost.start(view, start)
	h1 = more(h0)
	h2 = h1.scroll("#list", 18, 5)
	ids(h0) == "r0 r1 r2 r3 r4 r5 r6 r7 r8 r9"
		and h0.range("#list") == Ok({ start: 0, end: 10, len: 100, pinned: Err(None) })
		and h0.lawful()
		and ids(h1) == "r1 r2 r3 r5 r6 r7 r9 r10 r11 r13"
		and h1.range("#list") == Ok({ start: 0, end: 10, len: 75, pinned: Err(None) })
		and h1.lawful()
		and ids(h2) == "r25 r26 r27 r29 r30"
		and h2.range("#list") == Ok({ start: 18, end: 23, len: 75, pinned: Err(None) })
		and h2.lawful()
}

# A filter change after a scroll: to `lo` 2 (50 kept rows) the places stay (18 to 22); to `lo` 4
# (no kept row) no row is mounted and the `{:else}` shows.
expect {
	h1 = TestHost.start(view, start).scroll("#list", 18, 5)
	h2 = more(more(h1))
	h3 = more(more(more(more(h1))))
	ids(h1) == "r18 r19 r20 r21 r22"
		and ids(h2) == "r38 r39 r42 r43 r46"
		and h2.range("#list") == Ok({ start: 18, end: 23, len: 50, pinned: Err(None) })
		and h2.lawful()
		and h3.model().lo == 4
		and ids(h3) == ""
		and h3.html().contains("<p class=\"none\">No rows</p>")
		and h3.lawful()
}

# An item write and a drop reach the source row (the env entry is its source index). An item
# write that the filter reads (`n`) keeps the row while it stays kept.
expect {
	h1 = more(TestHost.start(view, start)).scroll("#list", 18, 5)
	h2 = TestHost.fire_on(h1, "#r26", 0, "click", "")
	h3 = TestHost.fire_on(h2, "#r25 button.drop", 0, "click", "")
	(h2.model().rows.get(26) ?? { id: 0, name: "", n: 0 }).n == 3
		and h2.html().contains("<p id=\"r26\" class=\"row\">r26 3<button")
		and h2.lawful()
		and h3.model().rows.len() == 99
		and !(h3.html().contains("id=\"r25\""))
		and ids(h3) == "r26 r27 r29 r30 r31"
		and h3.lawful()
}
