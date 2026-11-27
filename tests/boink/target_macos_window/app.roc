app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.View
import core.Ctx
import core.Lens
import core.Template
import core.TestHost
import macos.Mac
import Rows

# LW4: Rows.roc is boink's module of Rows.boink for the macOS target (run.sh gives
# `--target=macos`): `{#each rows as r (r) window={win}}` in a `list`
# (docs/TEMPLATES_DESIGN.md 5.13). The expects check the table form (C3) on the test host
# with the values of the `Mac.each_window` expects (packages/macos/Mac.roc), and that the
# template renders as `Mac.each_window` with the same item.
Model : Rows.Model

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), win: { ..Mac.list_window(3), overscan: 2 } }

view : View(Model)
view = Rows.view

ops : (U32 -> Ctx(Model)) -> Template(Model)
ops = Rows.ops

# 100 rows, 3 rows in sight, an overscan of 2 (the model of the Mac.roc expects).
start : Model
start = { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), win: { ..Mac.list_window(3), overscan: 2 } }

go : TestHost(Model), Str -> TestHost(Model)
go = |h, ev| TestHost.fire_on(h, "list", 0, "scroll", ev)

# The mounted rows, and the `rows` of the gaps.
mounted : Str -> Str
mounted = |html| Str.join_with(html.split_on("<row><text>").drop_first(1).map(|p| p.split_on("<").first() ?? ""), " ")

gaps : Str -> Str
gaps = |html| Str.join_with(html.split_on("rows=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

# The list part of a render: from `<list>` to `</list>`.
list_part : Str -> Str
list_part = |html| {
	after = html.split_on("<list>").drop_first(1).first() ?? ""
	"<list>${after.split_on("</list>").first() ?? ""}</list>"
}

# The table form: the first gap is the start index, the rows after it are in sight, the
# last gap is the rows after them; no filler and no `px`; a scroll event is "FIRST COUNT".
expect {
	h0 = TestHost.start(view, start)
	h1 = go(h0, "20 3")
	h2 = go(h1, "21 3")
	mounted(h0.html()) == "r0 r1 r2 r3 r4 r5"
		and gaps(h0.html()) == "0 94"
		and h0.lawful()
		and h1.model().win.top == 20
		and mounted(h1.html()) == "r18 r19 r20 r21 r22 r23 r24 r25"
		and gaps(h1.html()) == "18 74"
		and h1.lawful()
		and mounted(h2.html()) == "r19 r20 r21 r22 r23 r24 r25 r26"
		and gaps(h2.html()) == "19 73"
		and h2.lawful()
		and !(h2.html().contains("px"))
}

# A write of the list from the root block (the edit button drops the first row): the
# window keeps its place, so the rows in sight move up by one.
expect {
	h1 = TestHost.fire_on(go(TestHost.start(view, start), "20 3"), "button", 0, "click", "")
	h1.model().rows.len() == 99
		and mounted(h1.html()) == "r19 r20 r21 r22 r23 r24 r25 r26"
		and gaps(h1.html()) == "18 73"
		and h1.lawful()
}

# No row: the two gaps of 0 rows.
expect {
	h = TestHost.start(view, { ..start, rows: [] })
	mounted(h.html()) == "" and gaps(h.html()) == "0 0" and h.lawful()
}

# Parity with L3: the list renders as `Mac.each_window` with the same item, on each model
# (the start, scrolled, near the end, a window past the end, no row), and after the same
# scroll events on the test host.
l3 : View(Model)
l3 = Mac.each_window(
	[],
	Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
	|r| r,
	Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) }),
	Mac.row([], [Mac.text([], [View.text_of(|r| r)])]),
)

expect {
	w = start.win
	models = [
		start,
		{ ..start, win: { ..w, top: 20 } },
		{ ..start, win: { ..w, top: 97 } },
		{ ..start, win: { ..w, top: 500 } },
		{ ..start, win: { ..w, overscan: 0, height: 10 } },
		{ ..start, rows: [] },
	]
	models.all(|m| list_part(View.render(view, m)) == View.render(l3, m))
}

expect {
	steps = ["20 3", "21 3", "60 3", "0 3"]
	h = steps.fold(TestHost.start(view, start), |acc, ev| go(acc, ev))
	k = steps.fold(TestHost.start(l3, start), |acc, ev| go(acc, ev))
	list_part(h.html()) == k.html() and h.model() == k.model() and h.lawful()
}
