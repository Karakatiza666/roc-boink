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

# CSS on the elements of an inline `svg` (docs/BOINK_CONSOLIDATE.md SV1; svg_style.scm): Blitz
# gives usvg the svg as text, and usvg's own CSS reader splits values that are one declaration
# for Stylo. In `bad`, each square is 20x20 (400 px of ink); with the stroke that its value
# would set it is 30x30. In `good`, the pixel golden holds what styles draw.
Model : { on : Bool, hidden : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: True, hidden: False }

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\.pic { width: 40px; height: 40px; margin: 2px; }
	\\.pic svg { display: block; }
	\\.row { display: flex; }

pic : Str, List(View(Model)) -> View(Model)
pic = |id, kids|
	el("div", [attr("id", id), attr("class", "pic")], [el("svg", [attr("width", "40px"), attr("height", "40px"), attr("viewBox", "0 0 40 40")], kids)])

rect : List(Attr(Model)) -> View(Model)
rect = |attrs| el("rect", List.concat([attr("x", "10"), attr("y", "10"), attr("width", "20"), attr("height", "20")], attrs), [])

# A square whose style has the value `v` of `name`: from a style hole, or as the author's text.
hole : Str, Str, Str -> View(Model)
hole = |id, name, v| pic(id, [rect([attr("fill", "#080"), attr("stroke-width", "10"), Html.style_of(name, |m| if (m.on) v else "red")])])

fixed : Str, Str -> View(Model)
fixed = |id, style| pic(id, [rect([attr("fill", "#080"), attr("stroke-width", "10"), attr("style", style)])])

bad : View(Model)
bad =
	el(
		"div",
		[attr("class", "row"), Html.style_of("display", |m| if (m.hidden) "none" else "flex")],
		[
			hole("hole-1", "fill", "blue *stroke:#ff0000"),
			hole("hole-2", "fill", "f(g(a);stroke:red)"),
			hole("hole-3", "fill", "url(\");stroke:#ff0000;x:a\")"),
			hole("hole-4", "fill", "f(/*);stroke:#ff0000;a:/*)*/)"),
			hole("hole-5", "stop-color", "blue *stroke:#ff0000"),
			hole("hole-6", "opacity", "1 *opacity:0"),
			fixed("fixed-1", "fill: blue *stroke:#ff0000"),
			fixed("fixed-2", "fill: f(g(a);stroke:red)"),
			fixed("fixed-3", "fill: url(\");stroke:#ff0000;x:a\")"),
			fixed("fixed-4", "fill: f(/*);stroke:#ff0000;a:/*)*/)"),
			pic("prefixed", [rect([attr("fill", "#080"), attr("stroke-width", "10"), Html.attr_of("xlink:style", |_m| "fill: blue *stroke:#ff0000")])]),
		],
	)

# A gradient whose stops have a style; `stop-color` is a property Stylo does not know.
gradient : Str -> View(Model)
gradient = |id|
	el(
		"linearGradient",
		[attr("id", id)],
		[
			el("stop", [attr("offset", "0"), attr("style", "stop-color: #06c")], []),
			el("stop", [attr("offset", "1"), Html.style_of("stop-color", |_m| "#fc0"), Html.style_of("stop-opacity", |_m| "0.5")], []),
		],
	)

good : View(Model)
good =
	el(
		"div",
		[attr("id", "good"), attr("class", "row"), attr("style", "color: rgb(0, 128, 128)")],
		[
			pic("fill", [rect([Html.style_of("fill", |m| if (m.on) "#cc0033" else "#0033cc")])]),
			pic("stroke", [rect([attr("fill", "none"), Html.style_of("stroke", |_m| "blue"), Html.style_of("stroke-width", |_m| "4px"), Html.style_of("stroke-dasharray", |_m| "6 2")])]),
			pic("opacity", [rect([Html.style_of("opacity", |_m| "0.4")])]),
			pic("transform", [rect([Html.style_of("transform", |_m| "matrix(1, 0, 0.5, 1, -10, 0)")])]),
			pic("url", [el("defs", [], [gradient("g1")]), rect([Html.style_of("fill", |_m| "url(#g1)")])]),
			pic("current", [rect([Html.style_of("fill", |_m| "currentColor"), Html.style_of("stroke", |_m| "#000")])]),
			pic("text", [rect([attr("fill", "#ff0"), attr("style", "fill: rgba(0, 160, 0, 0.6); stroke: #f0f; stroke-width: 3; stroke-linejoin: round")])]),
			pic("sheet", [el("style", [], [text(".sq { fill: #888; stroke: #00f !important; stroke-width: 4 }")]), rect([attr("class", "sq"), attr("fill", "#f00"), attr("style", "fill: #0a0; stroke: #f00")])]),
			pic("blend", [rect([attr("fill", "#fc0")]), el("circle", [attr("cx", "10"), attr("cy", "20"), attr("r", "9"), attr("fill", "#0cf"), attr("style", "mix-blend-mode: multiply")], [])]),
			pic("marker", [el("defs", [], [el("marker", [attr("id", "m1"), attr("markerWidth", "4"), attr("markerHeight", "4"), attr("refX", "2"), attr("refY", "2")], [el("circle", [attr("cx", "2"), attr("cy", "2"), attr("r", "2"), attr("fill", "#c03")], [])])]), el("path", [attr("d", "M5 20H35"), attr("stroke", "#000"), attr("stroke-width", "2"), attr("style", "marker: url(#m1)")], [])]),
			pic("inherit", [el("g", [Html.style_of("fill", |_m| "#80f")], [rect([]), el("circle", [attr("cx", "5"), attr("cy", "5"), attr("r", "5"), attr("fill", "#000"), attr("style", "fill: inherit")], [])])]),
			pic("clip", [el("clipPath", [attr("id", "c1")], [el("circle", [attr("cx", "20"), attr("cy", "20"), attr("r", "8")], [])]), rect([Html.style_of("clip-path", |_m| "url(#c1)")])]),
		],
	)

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("style", [], [text(css)]),
			bad,
			good,
			el("div", [attr("class", "row")], [el("button", [attr("id", "flip"), Html.on_click(|m| { ..m, on: !m.on })], [text("Flip")]), el("button", [attr("id", "hide"), Html.on_click(|m| { ..m, hidden: True })], [text("Hide")])]),
		],
	)
