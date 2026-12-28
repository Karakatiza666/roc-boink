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

# `<progress>` and `<meter>` draw a track and a bar (Blitz patch 0071); their children are
# fallback content that has no box. gauges.scm, with a pixel golden and the accessible values.
# Rows, top to bottom: progress at 0.4, at 3 of 4 with `accent-color`, with no value
# (indeterminate), from the model, and right to left; then meters in the optimum, suboptimum
# and even less good regions.
Model : { done : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { done: 1 }

css : Str
css = "body { margin: 0; background: white; color: black; } p { margin: 4px 8px; } progress, meter { width: 200px; height: 16px; }"

row : Str, Str, List(Attr(Model)) -> View(Model)
row = |tag, id, attrs| el("p", [], [el(tag, [attr("id", id)].concat(attrs), [text("fallback")])])

view : View(Model)
view =
	el("main", [], [
		el("style", [], [text(css)]),
		row("progress", "part", [attr("value", "0.4")]),
		row("progress", "accent", [attr("value", "3"), attr("max", "4"), attr("style", "accent-color: rgb(40, 100, 220)")]),
		row("progress", "busy", []),
		row("progress", "model", [Html.attr_of("value", |m| m.done.to_str()), attr("max", "4")]),
		row("progress", "rtl", [attr("value", "0.25"), attr("dir", "rtl")]),
		row("meter", "good", [attr("min", "0"), attr("max", "10"), attr("value", "7")]),
		row("meter", "middle", [attr("max", "10"), attr("low", "3"), attr("high", "7"), attr("optimum", "1"), attr("value", "5")]),
		row("meter", "bad", [attr("max", "10"), attr("low", "3"), attr("high", "7"), attr("optimum", "1"), attr("value", "9")]),
		el("button", [attr("id", "step"), Html.on_click(|m| { ..m, done: m.done + 1 })], [text("Step")]),
	])
