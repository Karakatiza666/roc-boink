app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.Attr
import core.View
import core.Ctx
import "../../../examples/blitz/todos_l3/tw.css" as tw : Str

# Desktop work queue Q4 (docs/gpu/blitz-design.md 12, "Desktop work queue"): checkboxes and
# radio buttons paint their accent with `accent-color` (CSS UI 4 7.1; Stylo patch 0001
# builds the property for Servo, Blitz patch 0033 paints with it); accent.txt, a pixel
# golden. Rows: `auto` (the accent stays `color`), `accent-color` on the inputs, inherited
# from a parent, `currentcolor` (the input's own `color`), Tailwind's `accent-primary` from
# examples/blitz/todos_l3/tw.css, and disabled inputs (Blitz's gray whatever the accent). Q4a
# (CSS UI 4 7.1: "The UA must maintain contrast for legibility of the control"; Blitz patch
# 0034): a light accent (the tick and the radio button's gap turn black) and a dark one
# (they stay white). Q4b (CSS UI 4 7.1: a translucent accent is "pre-composed" over the
# Canvas system color; Blitz patch 0038): a half-transparent red on a blue row, with the
# inputs' own background transparent: the accent is the opaque pink of red over white
# (the blue does not show through), so the tick and the gap are black.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); color: rgb(0, 0, 0); }
	\\.row { display: flex; gap: 12px; padding: 6px 12px; }
	\\.row input { width: 24px; height: 24px; margin: 0; }
	\\#own input { accent-color: rgb(220, 30, 30); }
	\\#inherited { accent-color: rgb(0, 150, 60); }
	\\#current input { color: rgb(130, 40, 200); accent-color: currentcolor; }
	\\#disabled input { accent-color: rgb(220, 30, 30); }
	\\#light input { accent-color: #ffeb3b; }
	\\#dark input { accent-color: #1a237e; }
	\\#half { background: rgb(32, 64, 192); }
	\\#half input { background: transparent; accent-color: rgb(220 30 30 / 0.5); }

box : Str, List(Attr(Model)) -> View(Model)
box = |id, attrs| el("input", [attr("id", id), attr("type", "checkbox"), attr("checked", "")].concat(attrs), [])

dot : Str, Str, List(Attr(Model)) -> View(Model)
dot = |id, group, attrs| el("input", [attr("id", id), attr("type", "radio"), attr("name", group), attr("checked", "")].concat(attrs), [])

empty : Str, List(Attr(Model)) -> View(Model)
empty = |id, attrs| el("input", [attr("id", id), attr("type", "checkbox")].concat(attrs), [])

row : Str, List(View(Model)) -> View(Model)
row = |id, items| el("div", [attr("id", id), attr("class", "row")], items)

tw_class : List(Attr(Model))
tw_class = [attr("class", "accent-primary")]

view : View(Model)
view =
	el(
		"div",
		[attr("id", "accent")],
		[
			el("style", [], [text(tw)]),
			el("style", [], [text(css)]),
			row("auto", [box("auto-box", []), dot("auto-dot", "a", []), empty("auto-empty", [])]),
			row("own", [box("own-box", []), dot("own-dot", "b", []), empty("own-empty", [])]),
			row("inherited", [box("inherited-box", []), dot("inherited-dot", "c", []), empty("inherited-empty", [])]),
			row("current", [box("current-box", []), dot("current-dot", "d", []), empty("current-empty", [])]),
			row("tw", [box("tw-box", tw_class), dot("tw-dot", "e", tw_class), empty("tw-empty", tw_class)]),
			row("disabled", [box("disabled-box", [attr("disabled", "")]), dot("disabled-dot", "f", [attr("disabled", "")])]),
			row("light", [box("light-box", []), dot("light-dot", "g", []), empty("light-empty", [])]),
			row("dark", [box("dark-box", []), dot("dark-dot", "h", []), empty("dark-empty", [])]),
			row("half", [box("half-box", []), dot("half-dot", "i", []), empty("half-empty", [])]),
		],
	)
