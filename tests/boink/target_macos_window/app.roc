app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import core.Template
import core.TestHost
import macos.Mac
import Rows
import Keep

# LW4: Rows.roc is boink's module of Rows.boink for the macOS target (run.sh gives
# `--target=macos`): `{#each rows as r (r) window={win}}` in a `list`
# (docs/TEMPLATES_DESIGN.md 5.13). The expects check the table form (C3) on the test host
# with the values of the `Mac.each_window` expects (packages/macos/Mac.roc), and that the
# template renders as `Mac.each_window` with the same item.
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: (0.U64..<100).iter().map(|i| "r${i.to_str()}").collect(), win: { ..Mac.list_window(3), overscan: 2 } }

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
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

# LW6: Keep.roc, `{#each rows.keep_if(|r| r % 4 >= lo) as r (r) window={win}}` in a
# `list`: the window counts the kept rows. 100 rows, `lo` 1 keeps 75 (not 0, 4, 8, ...),
# `lo` 3 keeps 25 (3, 7, ..., 99). The button adds 1 to `lo`.
KeepModel : Keep.Model

kstart : KeepModel
kstart = { rows: (0.U64..<100).iter().collect(), win: { ..Mac.list_window(3), overscan: 2 }, lo: 0 }

kmore : TestHost(KeepModel) -> TestHost(KeepModel)
kmore = |h| TestHost.fire_on(h, "button", 0, "click", "")

kgo : TestHost(KeepModel), Str -> TestHost(KeepModel)
kgo = |h, ev| TestHost.fire_on(h, "list", 0, "scroll", ev)

# A filter change at the top, then a scroll: the gaps count kept rows. A filter change
# after a scroll past the kept rows: the start clamps to the kept length (no row, a top
# gap of the 25 kept rows); the list then sends its clamped first row (A5), "22 3".
expect {
	h0 = TestHost.start(Keep.view, kstart)
	h1 = kmore(h0)
	h2 = kgo(h1, "20 3")
	h3 = kmore(kmore(kgo(h1, "60 3")))
	h4 = kgo(h3, "22 3")
	mounted(h0.html()) == "0 1 2 3 4 5"
		and gaps(h0.html()) == "0 94"
		and mounted(h1.html()) == "1 2 3 5 6 7"
		and gaps(h1.html()) == "0 69"
		and h1.lawful()
		and mounted(h2.html()) == "25 26 27 29 30 31 33 34"
		and gaps(h2.html()) == "18 49"
		and h2.lawful()
		and h3.model().lo == 3
		and mounted(h3.html()) == ""
		and gaps(h3.html()) == "25 0"
		and h3.lawful()
		and mounted(h4.html()) == "83 87 91 95 99"
		and gaps(h4.html()) == "20 0"
		and h4.lawful()
		and !(h4.html().contains("px"))
}

# Parity with L3: the list renders as `Mac.each_window` over the filtered list (a computed
# list), on each model and after the same scroll events.
kl3 : View(KeepModel)
kl3 = Mac.each_window(
	[],
	Lens.new(|m| m.rows.keep_if(|r| r % 4 >= m.lo), |m, _| m),
	|r| r.to_str(),
	Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) }),
	Mac.row([], [Mac.text([], [View.text_of(|r| r.to_str())])]),
)

expect {
	w = kstart.win
	models = [
		kstart,
		{ ..kstart, lo: 1 },
		{ ..kstart, lo: 1, win: { ..w, top: 20 } },
		{ ..kstart, lo: 2, win: { ..w, top: 47 } },
		{ ..kstart, lo: 3, win: { ..w, top: 60 } },
		{ ..kstart, lo: 4 },
		{ ..kstart, rows: [] },
	]
	steps = ["20 3", "21 3", "60 3", "0 3"]
	h = steps.fold(TestHost.start(Keep.view, { ..kstart, lo: 1 }), kgo)
	k = steps.fold(TestHost.start(kl3, { ..kstart, lo: 1 }), kgo)
	models.all(|m| list_part(View.render(Keep.view, m)) == View.render(kl3, m))
		and list_part(h.html()) == k.html()
		and h.model() == k.model()
		and h.lawful()
}
