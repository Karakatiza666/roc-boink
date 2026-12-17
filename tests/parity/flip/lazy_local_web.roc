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
import core.Lazy
import html.Anim

# EI1 (docs/ANIMATION_DESIGN.md 4.7): lazy_cross_web.roc with a local fade. A lazy each has no
# place switch around a row, so the
# row's own intro and outro play when a model write inserts or removes it, and a row that
# crosses the edge still plays nothing (MC4b). One app on the web host, held to the
# same values by tests/parity/specs/lazy_local.scm (zig build spec-web).
#
# `#box` (at 40 px, 60 px high) is an `Html.each_lazy` over the rows `#r0` to `#r19` (20 px
# high), with an overscan of 1 (and `initial: 4`), so it mounts `#r0` to `#r3`. Each row has a global fade (1 s,
# linear) as its intro and outro, local (no `global`). `#ins` puts the row `#x` at index 0, the top of the list: `#x`
# plays its intro, and `#r3`, pushed out of the slice, goes at once. `#del` removes `#r0`,
# inside the slice: `#r0` plays its outro, and `#r4`, pulled into the slice, plays no intro.
Item : { id : Str }

Model : { rows : List(Item) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { rows: all }

all : List(Item)
all = (0.U64..<20).iter().map(|i| { id: "r${i.to_str()}" }).collect()

rows_lens : Lens(Model, List(Item))
rows_lens = Lens.new(|m| m.rows, |m, f| { ..m, rows: f(m.rows) })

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
			el(
				"div",
				[attr("id", "box")],
				[
					Html.each_lazy(
						rows_lens,
						|t| t.id,
						Lazy.{ initial: 4, overscan: 1 },
						el("div", [Html.attr_of("id", |t| t.id), attr("class", "it"), Html.transition(Anim.fade({ duration: 1000, easing: "linear" }))], []),
					),
				],
			),
		],
	)
