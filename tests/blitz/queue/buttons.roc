app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Desktop work queue Q3i (docs/gpu/blitz-design.md 12, "Desktop work queue"): a button's
# computed `auto` width is used as fit-content (HTML, button layout; Blitz patch 0053), also
# with `display: block`; buttons.txt. Each button holds a 60 by 20 px block, so its content
# width is 60 px whatever the font. In flex and grid layout the alignment stretches it.
Model : { log : List(Str) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [] }

note : Model, Str -> Model
note = |m, line| { ..m, log: m.log.append(line) }

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\button { margin: 0; padding: 0; border: 0; }
	\\.c { display: block; width: 60px; height: 20px; }
	\\#box { width: 300px; }
	\\#block { display: block; }
	\\#centred { display: block; margin: 0 auto; }
	\\#wide { display: block; width: 100%; }
	\\#column { display: flex; flex-direction: column; }
	\\#grid { display: grid; }
	\\#log { position: absolute; left: 310px; top: 0; margin: 0; width: 90px; min-height: 20px; }

button : Str -> View(Model)
button = |id| el("button", [attr("id", id), attr("type", "button"), Html.on_click(|m| note(m, id))], [el("span", [attr("class", "c")], [])])

view : View(Model)
view =
	el(
		"div",
		[attr("id", "buttons")],
		[
			el("style", [], [text(css)]),
			el("p", [attr("id", "log")], [text_of(|m| Str.join_with(m.log, "|"))]),
			el(
				"div",
				[attr("id", "box")],
				[
					button("block"),
					button("centred"),
					button("wide"),
					el("div", [attr("id", "column")], [button("in-column")]),
					el("div", [attr("id", "grid")], [button("in-grid")]),
				],
			),
		],
	)
