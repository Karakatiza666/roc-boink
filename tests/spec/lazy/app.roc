app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click_with, text, text_of]
import core.Lift
import core.Lens
import core.Lazy
import core.Attr
import core.Ctx
import core.View

# The app of tests/spec/specs/lazy_basic.scm and lazy_stripe.scm (WN3): lazy lists of 100 rows of
# 24 px in boxes of 7 rows, `initial: 7` and no overscan, so that a layout host (the web) and a host
# with no layout (TestHost) mount the same rows.
#   #box   the rows 0 to 99, a text field in each (the focus pin); `onrange` writes `shown` and counts
#          the events in `fires`
#   #odd   the rows with an odd id (`keep_if`: place 3 is the id 7)
#   #six   `stripe: 6`, with a CSS rule on `:nth-child(3n)`
Row : { id : U64, note : Str }

Model : { rows : List(Row), shown : Lazy.Shown, fires : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| {
	rows: (0.U64..<100).iter().map(|i| { id: i, note: "" }).collect(),
	shown: { start: 0, end: 0, len: 0, pinned: Err(None) },
	fires: 0,
}

rows_lens : Lens(Model, List(Row))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

key : Row -> Str
key = |r| r.id.to_str()

status : Model -> Str
status = |m| {
	pin = match m.shown.pinned {
		Ok(p) => p.to_str()
		Err(None) => "-"
	}
	"${(m.shown.start + 1).to_str()} to ${m.shown.end.to_str()} of ${m.shown.len.to_str()}, pin ${pin}"
}

row_view : View(Row)
row_view =
	el(
		"div",
		[Html.attr_of("id", |r| "r${r.id.to_str()}"), attr("class", "row")],
		[
			el("span", [attr("class", "label")], [text_of(|r| "row ${r.id.to_str()}")]),
			el("input", [attr("class", "note"), Html.prop_of("value", |r| r.note), Html.on_input(|v, r| { ..r, note: v })], []),
		],
	)

css : Str
css =
	\\body { margin: 0; }
	\\.box { height: 168px; width: 300px; overflow-y: auto; }
	\\.row { height: 24px; box-sizing: border-box; }
	\\#six .row:nth-child(3n) { background: rgb(255, 0, 0); }
	\\#box .row:nth-child(odd) { background: rgb(0, 128, 0); }

goto : Str, [Key(Str), Index(U64)] -> Attr(Model)
goto = |box, target|
	on_click_with(
		|m, ctx| {
			ctx.scroll_to!(box, target, Start)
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
			el("p", [attr("id", "status")], [text_of(status)]),
			el("p", [attr("id", "fires")], [text_of(|m| m.fires.to_str())]),
			el("button", [attr("id", "to50"), goto("#box", Index(50))], [text("to 50")]),
			el("button", [attr("id", "to-key30"), goto("#box", Key("30"))], [text("key 30")]),
			el("button", [attr("id", "to-key7"), goto("#odd", Key("7"))], [text("odd key 7")]),
			el("div", [attr("id", "box"), attr("class", "box")], [Html.each_lazy(rows_lens, key, Lazy.{ initial: 7, overscan: 0, on_range: |r, m| { ..m, shown: r, fires: m.fires + 1 } }, row_view)]),
			el("div", [attr("id", "odd"), attr("class", "box")], [Lift.each_lazy_kept(rows_lens, |r| r.id % 2 == 1, key, Lazy.{ initial: 7, overscan: 0 }, row_view)]),
			el("div", [attr("id", "six"), attr("class", "box")], [Html.each_lazy(rows_lens, key, Lazy.{ initial: 7, overscan: 0, stripe: 6 }, row_view)]),
		],
	)
