app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import core.TestHost
import html.Html
import Rows
import Plain

# Compile check of the golden Rows.roc and Plain.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): a windowed list over the kept
# items, `{#each rows.keep_if(|r| r.n >= lo) as row (row.id) window={win}}`
# (docs/TEMPLATES_DESIGN.md 5.13, step LW6). The window counts kept rows only.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

# 100 rows of 10 px in a 30 px box with an overscan of 2. Row i has n = i % 4, so `lo` 1
# keeps 75 rows (not 0, 4, 8, ...), `lo` 2 keeps 50, `lo` 3 keeps 25, `lo` 4 keeps none.
start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}", n: (i % 4).to_i64_wrap() }).collect(), win: { ..Html.list_window(10, 30), overscan: 2 }, lo: 0 }

go : TestHost(Model), Str -> TestHost(Model)
go = |h, ev| TestHost.fire_on(h, "#list", 0, "scroll", ev)

more : TestHost(Model) -> TestHost(Model)
more = |h| TestHost.fire_on(h, "button.lo", 0, "click", "")

# The ids of the mounted rows, and the spacer heights.
ids : TestHost(m) -> Str
ids = |h| Str.join_with(TestHost.html(h).split_on("<p id=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

spacers : TestHost(m) -> Str
spacers = |h| Str.join_with(TestHost.html(h).split_on("height: ").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

# All rows kept at the start: the window of the plain windowed list. A filter change
# (`lo` 1, 75 kept rows) at the top: kept places 0 to 5. Then a scroll to 200 px: kept
# places 18 to 25 (source rows 25 to 34 without 28 and 32), 18 kept rows above, 49 below.
expect {
	h0 = TestHost.start(view, start)
	h1 = more(h0)
	h2 = go(h1, "200 30")
	ids(h0) == "r0 r1 r2 r3 r4 r5"
		and spacers(h0) == "0px 0px 940px"
		and h0.lawful()
		and ids(h1) == "r1 r2 r3 r5 r6 r7"
		and spacers(h1) == "0px 0px 690px"
		and h1.lawful()
		and ids(h2) == "r25 r26 r27 r29 r30 r31 r33 r34"
		and spacers(h2) == "180px 0px 490px"
		and h2.lawful()
}

# A filter change after a scroll. To `lo` 2 (50 kept rows): the window keeps its place,
# kept places 18 to 25. To `lo` 3 (25 kept rows), the window is past the kept rows: the
# start clamps to the kept length, no row is mounted, the top spacer is the 25 kept rows.
# The box then has 250 px of content, so the host clamps its scroll offset and sends the
# event (220 px): the window starts at kept place 20, the last rows are in view.
expect {
	h1 = go(TestHost.start(view, start), "200 30")
	h2 = more(more(h1))
	h3 = go(more(go(h1, "500 30")), "0 30")
	h4 = more(more(more(go(h1, "500 30"))))
	h5 = go(h4, "220 30")
	ids(h1) == "r18 r19 r20 r21 r22 r23 r24 r25"
		and ids(h2) == "r38 r39 r42 r43 r46 r47 r50 r51"
		and spacers(h2) == "180px 0px 240px"
		and h2.lawful()
		and ids(h3) == "r1 r2 r3 r5 r6 r7"
		and h3.lawful()
		and h4.model().lo == 3
		and ids(h4) == ""
		and spacers(h4) == "250px 0px"
		and h4.lawful()
		and ids(h5) == "r83 r87 r91 r95 r99"
		and spacers(h5) == "200px 0px 0px"
		and h5.lawful()
}

# The focused row stays mounted when it scrolls out, at its kept place: source row 29 is
# kept place 21 (`lo` 1). `focus_at` is its source index. A filter that drops the focused
# row pins nothing.
expect {
	h1 = go(more(TestHost.start(view, start)), "200 30")
	h2 = TestHost.fire_on(h1, "#r29", 0, "focusin", "")
	h3 = go(h2, "600 30")
	h4 = go(more(h3), "200 30")
	h2.model().win.focus == "29"
		and h2.model().win.focus_at == 29
		and ids(h3) == "r29 r78 r79 r81 r82 r83 r85 r86 r87"
		and spacers(h3) == "210px 360px 0px 90px"
		and h3.lawful()
		and !(ids(h4).contains("r29"))
		and ids(h4) == "r38 r39 r42 r43 r46 r47 r50 r51"
		and h4.lawful()
}

# An item write and a drop reach the source row (the env entry is its source index). An
# item write that the filter reads (`n`) keeps the row while it stays kept.
expect {
	h1 = go(more(TestHost.start(view, start)), "200 30")
	h2 = TestHost.fire_on(h1, "#r26", 0, "click", "")
	h3 = TestHost.fire_on(h2, "#r25 button.drop", 0, "click", "")
	(h2.model().rows.get(26) ?? { id: 0, name: "", n: 0 }).n == 3
		and h2.html().contains("<p id=\"r26\" class=\"row\">r26 3<button")
		and h2.lawful()
		and h3.model().rows.len() == 99
		and !(h3.html().contains("id=\"r25\""))
		and ids(h3) == "r26 r27 r29 r30 r31 r33 r34 r35"
		and h3.lawful()
}

# No kept row: the `{:else}`, between the spacers. `all` keeps every row again.
expect {
	h1 = more(more(more(more(TestHost.start(view, start)))))
	h2 = TestHost.fire_on(h1, "button.all", 0, "click", "")
	h1.html().contains("<p class=\"none\">No rows</p>")
		and ids(h1) == ""
		and h1.lawful()
		and ids(h2) == "r0 r1 r2 r3 r4 r5"
		and !(h2.html().contains("No rows"))
		and h2.lawful()
}

# Parity with L3: the template renders as `Html.each_window` over the filtered list (a
# computed list, as in `Lift.each_window`'s EW1 expect), with the same item. A pinned row's
# `focus_at` is its source index in the template and its kept place in the L3 form.
PlainModel : Plain.Model

l3 : View(PlainModel)
l3 = Html.each_window(
	[Html.attr("class", "box"), Html.attr("id", "box")],
	Lens.new(|m| m.lines.keep_if(|l| l.n >= m.lo), |m, _| m),
	|l| l.id.to_str(),
	Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) }),
	Html.el("p", [Html.attr_of("id", |l| l.name)], [Html.text_of(|l| l.name)]),
)

lines : List({ id : U64, name : Str, n : I64 })
lines = (0.U64..<100).iter().map(|i| { id: i, name: "l${i.to_str()}", n: (i % 4).to_i64_wrap() }).collect()

expect {
	w = { ..Html.list_window(10, 30), overscan: 2 }
	same = [
		{ lines, win: w, lo: 0 },
		{ lines, win: w, lo: 1 },
		{ lines, win: { ..w, top: 210 }, lo: 1 },
		{ lines, win: { ..w, top: 210 }, lo: 2 },
		{ lines, win: { ..w, top: 600 }, lo: 3 },
		{ lines, win: { ..w, top: 130, stripe: 6 }, lo: 1 },
		{ lines, win: w, lo: 4 },
		{ lines: [], win: w, lo: 0 },
	]
	# (template model, L3 model): source row 29 is kept place 21, source row 70 is kept place 52.
	pinned = [
		({ lines, win: { ..w, top: 600, focus: "29", focus_at: 29 }, lo: 1 }, { lines, win: { ..w, top: 600, focus: "29", focus_at: 21 }, lo: 1 }),
		({ lines, win: { ..w, focus: "70", focus_at: 70 }, lo: 1 }, { lines, win: { ..w, focus: "70", focus_at: 52 }, lo: 1 }),
	]
	same.all(|m| View.render(Plain.view, m) == View.render(l3, m))
		and pinned.all(|(a, b)| View.render(Plain.view, a) == View.render(l3, b))
		and TestHost.lawful(TestHost.start(Plain.view, { lines, win: w, lo: 1 }))
}

# The same scroll events on the template and on the L3 form give the same DOM and model.
expect {
	m0 = { lines, win: { ..Html.list_window(10, 30), overscan: 2 }, lo: 1 }
	steps = ["200 30", "210 30", "600 30", "5000 30", "0 30"]
	scroll = |h, ev| TestHost.fire_on(h, "#box", 0, "scroll", ev)
	h = steps.fold(TestHost.start(Plain.view, m0), scroll)
	k = steps.fold(TestHost.start(l3, m0), scroll)
	h.html() == k.html() and h.model() == k.model() and h.lawful()
}

# A scroll by one row with a filter (mode 4) keeps the lines that stay: it calls the two
# keys holes, the two spacer holes and the holes of the one new line (its place hole and
# its name hole, for the id and the text), and no hole of a line that stays: 7 calls, as
# the L3 form. A scroll inside a row mounts no line: it calls only the 4 holes of the plan
# (keys, fill keys, top, bottom). Each of them runs the filter once over the list, so a
# scroll event runs the filter 4 times for each item (risk R5; 3 on macOS, no fill keys).
expect {
	m0 = { lines, win: { ..Html.list_window(10, 30), overscan: 2 }, lo: 1 }
	h0 = TestHost.start(Plain.view, m0)
	h1 = TestHost.fire_on(h0, "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#box", 0, "scroll", "210 30")
	h3 = TestHost.fire_on(h2, "#box", 0, "scroll", "215 30")
	k0 = TestHost.start(l3, m0)
	k2 = TestHost.fire_on(TestHost.fire_on(k0, "#box", 0, "scroll", "200 30"), "#box", 0, "scroll", "210 30")
	TestHost.evals(h2) == 7
		and TestHost.evals(k2) == 7
		and h2.html() == k2.html()
		and TestHost.evals(h3) == 4
		and h3.html() == h2.html()
		and h2.lawful()
		and h3.lawful()
}
