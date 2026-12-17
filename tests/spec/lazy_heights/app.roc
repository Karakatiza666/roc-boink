app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text]
import core.Attr
import core.Lens
import core.Lazy
import core.Ctx
import core.View

# The app of tests/spec/specs/lazy_heights.scm (WN3): 1,000 rows in a box of 200 px, the height of a
# row 60 px when its id is a multiple of 3, else 20 px. `#grow` makes row 1 100 px high.
Row : { id : U64, h : U64 }

Model : { rows : List(Row) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { rows: (0.U64..<1000).iter().map(|i| { id: i, h: if i % 3 == 0 60 else 20 }).collect() }

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

row_view : View(Row)
row_view =
	el(
		"div",
		[Html.attr_of("id", |r| "r${r.id.to_str()}"), Html.attr_of("style", |r| "height: ${r.h.to_str()}px; box-sizing: border-box")],
		[],
	)

css : Str
css =
	\\body { margin: 0; }
	\\#box { height: 200px; width: 300px; overflow-y: auto; scrollbar-width: none; }

go : U64, [Start, Center, End, Nearest] -> Attr(Model)
go = |i, align|
	on_click_with(
		|m, ctx| {
			ctx.scroll_to!("#box", Index(i), align)
			m
		},
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("div", [attr("id", "box")], [Html.each_lazy(rows_lens, |r| r.id.to_str(), Lazy.{}, row_view)]),
			el("button", [attr("id", "to0"), go(0, Start)], [text("to 0")]),
			el("button", [attr("id", "to500"), go(500, Start)], [text("to 500")]),
			el("button", [attr("id", "near501"), go(501, Nearest)], [text("near 501")]),
			el("button", [attr("id", "grow"), on_click_with(|m, _ctx| { ..m, rows: m.rows.map(|r| if r.id == 1 { ..r, h: 100 } else r) })], [text("grow")]),
		],
	)
