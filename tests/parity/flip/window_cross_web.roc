app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text]
import core.View
import core.Lens
import core.Ctx
import html.Anim

# MC4b (docs/ANIMATION_DESIGN.md 4.7): a row that crosses the edge of a windowed each plays
# nothing. One app on two hosts, held to the same values by
# tests/parity/specs/window_cross.scm (zig build spec-web, spec-blitz).
#
# `#box` (at 40 px, 60 px high) is an `Html.each_window` over the rows `#r0` to `#r19` (20 px
# high), with no overscan, so it mounts `#r0` to `#r3`. Each row has a global fade (1 s,
# linear) as its intro and outro (window_local_web.roc has the local one). `#ins` puts the row `#x` at index 0, the top of the full window: `#x`
# plays its intro, and `#r3`, pushed out of the window, goes at once. `#del` removes `#r0`,
# inside the window: `#r0` plays its outro, and `#r4`, pulled into the window, plays no intro.
Item : { id : Str }

Model : { rows : List(Item), win : Html.ListWindow }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: all, win: { ..Html.list_window(20, 60), overscan: 0 } }

all : List(Item)
all = (0.U64..<20).iter().map(|i| { id: "r${i.to_str()}" }).collect()

rows_lens : Lens(Model, List(Item))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

win_lens : Lens(Model, Html.ListWindow)
win_lens = Lens.new(|m| m.win, |m, f| { ..m, win: f(m.win) })

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\button { display: block; height: 20px; margin: 0; padding: 0; border: 0; }
	\\#box { height: 60px; width: 120px; overflow-y: auto; }
	\\.it { width: 100px; height: 20px; margin: 0; padding: 0; background: rgb(0, 0, 255); }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "ins"), on_click(|m| { ..m, rows: [{ id: "x" }].concat(m.rows) })], [text("ins")]),
			el("button", [attr("id", "del"), on_click(|m| { ..m, rows: m.rows.keep_if(|t| t.id != "r0") })], [text("del")]),
			Html.each_window(
				[attr("id", "box")],
				rows_lens,
				|t| t.id,
				win_lens,
				el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.transition(Anim.fade({ duration: 1000, easing: "linear" }).global())], []),
			),
		],
	)
