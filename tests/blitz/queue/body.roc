app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Desktop work queue Q2f (docs/gpu/blitz-design.md 12, "Desktop work queue"): the body's
# `overflow` is applied to the viewport (CSS Overflow 3, Blitz patch 0029). A 100 px high
# body with `overflow: hidden` does not clip its content (a tall box, a z-indexed box) and
# the viewport does not scroll by wheel; body.txt.
Model : { log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [] }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

css : Str
css =
	\\body { margin: 0; height: 100px; overflow: hidden; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\#log { position: absolute; left: 200px; top: 8px; margin: 0; width: 90px; min-height: 20px; }
	\\#tall { width: 80px; height: 220px; background: rgb(0, 100, 200); }
	\\#z { position: relative; z-index: 1; left: 100px; top: -220px; width: 80px; height: 220px; background: rgb(0, 150, 100); }
	\\#rest { height: 1000px; }

view : View(Model)
view =
	el(
		"div",
		[attr("id", "body")],
		[
			el("style", [], [text(css)]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
			el("div", [attr("id", "tall"), Html.on_click(|m| note(m, "tall"))], []),
			el("div", [attr("id", "z"), Html.on_click(|m| note(m, "z"))], []),
			el("div", [attr("id", "rest")], []),
		],
	)
