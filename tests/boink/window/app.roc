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
# (scripts/boink-test.sh runs `roc check` and `roc test`): a windowed list,
# `{#each rows as row, i (row.id) window={win}}` (docs/TEMPLATES_DESIGN.md 5.13).
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

# 100 rows of 10 px in a 30 px box with an overscan of 2.
start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}", n: 0 }).collect(), win: { ..Html.list_window(10, 30), overscan: 2 }, mark: "" }

go : TestHost(Model), Str -> TestHost(Model)
go = |h, ev| TestHost.fire_on(h, "#list", 0, "scroll", ev)

# The ids of the mounted rows, and the spacer heights.
ids : TestHost(m) -> Str
ids = |h| Str.join_with(TestHost.html(h).split_on("<p id=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

spacers : TestHost(m) -> Str
spacers = |h| Str.join_with(TestHost.html(h).split_on("height: ").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

# The rows in view and the spacers at the start; after a scroll to 200 px (rows 18 to 25)
# and by one more row; the render law after each step.
expect {
	h0 = TestHost.start(view, start)
	h1 = go(h0, "200 30")
	h2 = go(h1, "210 30")
	ids(h0) == "r0 r1 r2 r3 r4 r5"
	and spacers(h0) == "0px 0px 940px"
	and h0.lawful()
	and h1.model().win.top == 200
	and ids(h1) == "r18 r19 r20 r21 r22 r23 r24 r25"
	and spacers(h1) == "180px 0px 740px"
	and h1.lawful()
	and ids(h2) == "r19 r20 r21 r22 r23 r24 r25 r26"
	and spacers(h2) == "190px 730px"
	and h2.lawful()
}

# The focused row stays mounted when it scrolls out above or below, with a gap spacer
# between it and the window; focusout unpins it.
expect {
	h1 = go(TestHost.start(view, start), "200 30")
	h2 = TestHost.fire_on(h1, "#r20", 0, "focusin", "")
	h3 = go(h2, "600 30")
	h4 = go(h3, "0 30")
	h5 = TestHost.fire_on(h4, "#r20", 0, "focusout", "")
	h2.model().win.focus == "20"
	and h2.model().win.focus_at == 20
	and ids(h3) == "r20 r58 r59 r60 r61 r62 r63 r64 r65"
	and spacers(h3) == "200px 0px 370px 340px"
	and h3.lawful()
	and ids(h4) == "r0 r1 r2 r3 r4 r5 r20"
	and spacers(h4) == "0px 0px 140px 0px 790px"
	and h4.lawful()
	and ids(h5) == "r0 r1 r2 r3 r4 r5"
	and h5.lawful()
}

# An item write and the index: the row at index 52 in the list, not at its place in the
# window. A drop removes the row from the list. An outer field refreshes the mounted rows.
expect {
	h1 = go(TestHost.start(view, start), "500 30")
	h2 = TestHost.fire_on(h1, "#r52", 0, "click", "")
	h3 = TestHost.fire_on(h2, "#r52 button.drop", 0, "click", "")
	h4 = TestHost.fire_on(h3, "button.mark", 0, "click", "")
	(h2.model().rows.get(52) ?? { id: 0, name: "", n: 0 }).n == 1
	and h2.html().contains("<p id=\"r52\" class=\"row\">52: r52 1<button")
	and h2.lawful()
	and h3.model().rows.len() == 99
	and !h3.html().contains("id=\"r52\"")
	and h3.html().contains("<p id=\"r53\" class=\"row\">52: r53 0<button")
	and h3.lawful()
	and h4.html().contains("52: r53 0!<button")
	and h4.lawful()
}

# No row: the `{:else}`, between the spacers.
expect {
	h = TestHost.start(view, { ..start, rows: [] })
	h.html().contains("<p class=\"none\">No rows</p>") and ids(h) == "" and h.lawful()
}

# Parity with L3: the template renders as `Html.each_window` with the same item, on each
# model (the start, scrolled, a pinned row above and below, a stripe of 6, no line).
PlainModel : Plain.Model

l3 : View(PlainModel)
l3 = Html.each_window(
	[Html.attr("class", "box"), Html.attr("id", "box")],
	Lens.new(|m| m.lines, |m, f| { ..m, lines: f(m.lines) }),
	|l| l.id.to_str(),
	Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) }),
	Html.el("p", [Html.attr_of("id", |l| l.name)], [Html.text_of(|l| l.name)]),
)

expect {
	lines = (0.U64..<100).iter().map(|i| { id: i, name: "l${i.to_str()}" }).collect()
	w = { ..Html.list_window(10, 30), overscan: 2 }
	models = [
		{ lines, win: w },
		{ lines, win: { ..w, top: 210 } },
		{ lines, win: { ..w, top: 600, focus: "20", focus_at: 20 } },
		{ lines, win: { ..w, top: 0, focus: "70", focus_at: 70 } },
		{ lines, win: { ..w, top: 130, stripe: 6 } },
		{ lines: [], win: w },
	]
	models.all(|m| View.render(Plain.view, m) == View.render(l3, m))
		and TestHost.lawful(TestHost.start(Plain.view, { lines, win: w }))
}

# A scroll by one row (mode 4) keeps the lines that stay: it calls the two keys holes,
# the two spacer holes and the holes of the one new line (its place hole and its name
# hole, for the id and the text), and no hole of a line that stays: 7 calls, as
# `Html.each_window` (packages/html/Html.roc). (Rows.view has an outer field, `mark`: on
# this host, which has no read sets, every write refreshes all mounted rows of such a list.
# The l3-sets gate counts the calls on a host with sets.)
expect {
	lines = (0.U64..<100).iter().map(|i| { id: i, name: "l${i.to_str()}" }).collect()
	h0 = TestHost.start(Plain.view, { lines, win: { ..Html.list_window(10, 30), overscan: 2 } })
	h1 = TestHost.fire_on(h0, "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#box", 0, "scroll", "210 30")
	h3 = TestHost.start(l3, h0.model())
	h4 = TestHost.fire_on(TestHost.fire_on(h3, "#box", 0, "scroll", "200 30"), "#box", 0, "scroll", "210 30")
	TestHost.evals(h2) == 7 and TestHost.evals(h4) == 7 and h2.html() == h4.html() and h2.lawful()
}
