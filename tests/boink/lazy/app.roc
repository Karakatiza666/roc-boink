app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lazy
import core.Lens
import core.Lift
import core.TestHost
import html.Html
import Rows
import Plain

# Compile check of the golden Rows.roc and Plain.roc, and expects on the test host
# (scripts/boink-test.sh runs `roc check` and `roc test`): a lazy list,
# `{#each rows as row, i (row.id) lazy={{ initial: 20, overscan: 8 }} onrange={|r| shown = r}}`
# (docs/TEMPLATES_DESIGN.md 5.13). The test host has no layout: it mounts places [0, initial),
# and a `scroll` moves them.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view

start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}", n: 0 }).collect(), shown: { start: 0, end: 0, len: 0, pinned: Err(None) }, mark: "" }

# The ids of the mounted rows.
ids : TestHost(m) -> Str
ids = |h| Str.join_with(TestHost.html(h).split_on("<p id=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

first_ids : U64 -> Str
first_ids = |n| Str.join_with((0.U64..<n).iter().map(|i| "r${i.to_str()}").collect(), " ")

# The first `initial` rows are mounted, with no spacer; the range handler got the rows in view
# (the mount's range event); the render law holds.
expect {
	h = TestHost.start(view, start)
	ids(h) == first_ids(20)
		and h.model().shown == { start: 0, end: 20, len: 100, pinned: Err(None) }
		and h.range("#list") == Ok({ start: 0, end: 20, len: 100, pinned: Err(None) })
		and !h.html().contains("spacer")
		and h.lawful()
}

# A scroll moves the places (`TestHost.scroll`): the rows at places 40 to 44, the range event.
expect {
	h = TestHost.start(view, start).scroll("#list", 40, 5)
	ids(h) == "r40 r41 r42 r43 r44"
		and h.model().shown == { start: 40, end: 45, len: 100, pinned: Err(None) }
		and h.html().contains("<p id=\"r40\" class=\"row\">40: r40 0")
		and h.lawful()
}

# An item write and the index: the row at index 42 in the list, not at its place in the slice.
# A drop removes the row from the list (the rows after it move up); an outer field refreshes
# the mounted rows; the range event follows the new length.
expect {
	h1 = TestHost.start(view, start).scroll("#list", 40, 5)
	h2 = TestHost.fire_on(h1, "#r42", 0, "click", "")
	h3 = TestHost.fire_on(h2, "#r42 button.drop", 0, "click", "")
	h4 = TestHost.fire_on(h3, "button.mark", 0, "click", "")
	(h2.model().rows.get(42) ?? { id: 0, name: "", n: 0 }).n == 1
		and h2.html().contains("<p id=\"r42\" class=\"row\">42: r42 1")
		and h2.lawful()
		and h3.model().rows.len() == 99
		and ids(h3) == "r40 r41 r43 r44 r45"
		and h3.html().contains("<p id=\"r43\" class=\"row\">42: r43 0")
		and h3.model().shown.len == 99
		and h3.lawful()
		and h4.html().contains("42: r43 0!")
		and h4.lawful()
}

# The status text follows the range event. The `inc` button edits the list (`rows.map(...)`: the
# handler takes a `Ctx` and reports the changed items to the lazy each, PF3); the test host runs
# such a handler only with `fire_on_with!` (tests/native/edit_writes.roc), so this case checks
# its lowering (`boink explain` of Rows.boink: the `map` row) and the compile.
expect {
	h = TestHost.start(view, start).scroll("#list", 40, 5)
	h.html().contains("<p class=\"status\">40 to 45 of 100</p>")
}

# No row: the `{:else}`; a list shorter than `initial` mounts all its rows.
expect {
	h = TestHost.start(view, { ..start, rows: [] })
	short = TestHost.start(view, { ..start, rows: start.rows.take_first(3) })
	h.html().contains("<p class=\"none\">No rows</p>")
		and ids(h) == ""
		and h.model().shown.len == 0
		and h.lawful()
		and ids(short) == "r0 r1 r2"
		and short.model().shown == { start: 0, end: 3, len: 3, pinned: Err(None) }
		and !short.html().contains("No rows")
}

# Parity with L3: the template renders as `Lift.each_lazy` with the same item, on each model,
# at the start and after scrolls; the render law at each step.
PlainModel : Plain.Model

l3 : View(PlainModel)
l3 = Html.el(
	"div",
	[Html.attr("class", "box"), Html.attr("id", "box")],
	[
		Lift.each_lazy(
			Lens.new(|m| m.lines, |m, f| { ..m, lines: f(m.lines) }),
			|l| l.id.to_str(),
			Lazy.{ initial: 7 },
			Html.el("p", [Html.attr_of("id", |l| l.name)], [Html.text_of(|l| l.name)]),
		),
	],
)

lines_of : U64 -> PlainModel
lines_of = |n| { lines: (0.U64..<n).iter().map(|i| { id: i, name: "l${i.to_str()}" }).collect() }

expect {
	models = [lines_of(100), lines_of(5), lines_of(0)]
	same = models.all(|m| View.render(Plain.view, m) == View.render(l3, m))
	scrolled = |v| TestHost.start(v, lines_of(100)).scroll("#box", 30, 4).scroll("#box", 95, 10)
	same
		and TestHost.html(scrolled(Plain.view)) == TestHost.html(scrolled(l3))
		and TestHost.range(scrolled(Plain.view), "#box") == TestHost.range(scrolled(l3), "#box")
		and TestHost.lawful(scrolled(Plain.view))
		and TestHost.lawful(TestHost.start(Plain.view, lines_of(100)))
}

# The template calls as many holes as `Lift.each_lazy` for the mount and a scroll.
expect {
	h = TestHost.start(Plain.view, lines_of(100)).scroll("#box", 10, 4)
	g = TestHost.start(l3, lines_of(100)).scroll("#box", 10, 4)
	TestHost.evals(h) == TestHost.evals(g)
}
