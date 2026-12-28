app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Ctx

# Text wraps around a `float` (Blitz's feature `floats`). floats.scm, a pixel golden: a box
# floating left, one floating right, and `clear: both` under them.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

css : Str
css =
	\\body { margin: 0; background: white; color: black; }
	\\main { width: 240px; margin: 8px; }
	\\div { width: 60px; height: 40px; margin: 2px 6px; background: teal; }
	\\#left { float: left; }
	\\#right { float: right; }
	\\#after { clear: both; }

words : Str
words = "Text beside a floating box wraps around it over several lines of the paragraph and then goes under the box."

view : View(Model)
view =
	el("main", [], [
		el("style", [], [text(css)]),
		el("div", [attr("id", "left")], []),
		el("p", [], [text(words)]),
		el("div", [attr("id", "right")], []),
		el("p", [], [text(words)]),
		el("div", [attr("id", "after")], []),
	])
