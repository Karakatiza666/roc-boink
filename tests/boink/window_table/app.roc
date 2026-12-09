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
import Table

# Compile check of the golden Table.roc, and expects on the test host: a windowed list in
# a `tbody` (docs/TEMPLATES_DESIGN.md 5.13). Its spacers are `tr`s; the scroll handler is
# on the `div` around the table.
Model : Table.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Table.view

start : Model
start = { rows: (0.U64..<100).iter().map(|i| { id: i, name: "r${i.to_str()}" }).collect(), ui: { win: { ..Html.list_window(10, 30), overscan: 2 } } }

ids : TestHost(m) -> Str
ids = |h| Str.join_with(TestHost.html(h).split_on("<tr id=\"").drop_first(1).map(|p| p.split_on("\"").first() ?? ""), " ")

# The same view in L3: `Html.window_rows` with `tr` spacers in the `tbody`, the scroll
# handler on the `div`.
l3 : View(Model)
l3 = {
	win = Lens.new(|m| m.ui.win, |m, f| { ..m, ui: { ..m.ui, win: f(m.ui.win) } })
	rows = Html.window_rows(
		Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) }),
		|r| r.id.to_str(),
		win,
		"tr",
		Html.el("tr", [Html.attr_of("id", |r| r.name)], [Html.el("td", [], [Html.text_of(|r| r.name)])]),
	)
	Html.el(
		"div",
		[Html.attr("class", "box"), Html.attr("id", "box"), Html.on_window_scroll(win)],
		[Html.el("table", [], [Html.el("thead", [], [Html.el("tr", [], [Html.el("th", [], [Html.text("Name")])])]), Html.el("tbody", [], rows)])],
	)
}

# The scroll event of the `div` moves the window: the rows in view, `tr` spacers in the
# `tbody`, the render law; the render equals the L3 view's on each model.
expect {
	h0 = TestHost.start(view, start)
	h1 = TestHost.fire_on(h0, "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#box", 0, "scroll", "210 30")
	ids(h0) == "r0 r1 r2 r3 r4 r5"
	and h0.html().contains("<tbody><tr class=\"boink-spacer\" aria-hidden=\"true\" style=\"height: 0px\"></tr><tr class=\"boink-spacer\" aria-hidden=\"true\" style=\"height: 0px\"></tr><tr id=\"r0\">")
	and h0.lawful()
	and h1.model().ui.win.top == 200
	and ids(h1) == "r18 r19 r20 r21 r22 r23 r24 r25"
	and h1.lawful()
	and ids(h2) == "r19 r20 r21 r22 r23 r24 r25 r26"
	and h2.lawful()
	and [h0, h1, h2].all(|h| View.render(view, h.model()) == View.render(l3, h.model()))
}

# A focused row stays mounted while it is scrolled out (the pin handlers on the `tr`).
expect {
	h1 = TestHost.fire_on(TestHost.start(view, start), "#box", 0, "scroll", "200 30")
	h2 = TestHost.fire_on(h1, "#r20", 0, "focusin", "")
	h3 = TestHost.fire_on(h2, "#box", 0, "scroll", "600 30")
	ids(h3) == "r20 r58 r59 r60 r61 r62 r63 r64 r65" and h3.lawful() and View.render(view, h3.model()) == View.render(l3, h3.model())
}
