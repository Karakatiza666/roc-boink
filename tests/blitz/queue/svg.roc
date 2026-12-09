app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text]
import core.View
import core.Lens
import core.Ctx

# Desktop work queue Q0 (docs/gpu/blitz-design.md 12, "Desktop work queue"): a template part
# cloned into an `svg` gets the SVG namespace, a part cloned into a `foreignObject` (or a
# MathML text element) the HTML one, as in a browser and in `runtime.js` (`childNs`). The
# app that found it: an `each` of `path` in an `svg` put every path in the DOM, and Blitz
# drew none (svg.txt). Each shape is in a `div` with an id, so `expect ink` counts the
# pixels it paints in the div's content box.
Shape : { k : Str, d : Str }

Model : { paths : List(Shape), next : U64, mode : Str, fo : Bool, inner : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	paths: [{ k: "0", d: "M0 0h20v20h-20Z" }, { k: "1", d: "M40 0h20v20h-20Z" }],
	next: 2,
	mode: "rect",
	fo: False,
	inner: False,
}

paths_lens : Lens(Model, List(Shape))
paths_lens = Lens.new(|m| m.paths, |m, f| { ..m, paths: f(m.paths) })

# A 10x10 square further right for each click of #add.
add : Model -> Model
add = |m| {
	x = 80 + 15 * m.next
	{ ..m, paths: m.paths.append({ k: m.next.to_str(), d: "M${x.to_str()} 0h10v10h-10Z" }), next: m.next + 1 }
}

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; color: rgb(20, 20, 20); background: rgb(255, 255, 255); }
	\\button { font-size: 14px; padding: 2px 8px; margin: 4px; }
	\\.pic { margin: 4px; height: 40px; }
	\\.pic svg { display: block; }
	\\#fo-div { background: rgb(0, 120, 0); width: 30px; height: 10px; }

svg : List(View(Model)) -> View(Model)
svg = |kids| el("svg", [attr("width", "300px"), attr("height", "20px"), attr("viewBox", "0 0 300 20")], kids)

path : View(Shape)
path = el("path", [Html.attr_of("d", |p| p.d), Html.attr_of("id", |p| "p${p.k}"), attr("fill", "#c03")], [])

shape : Str -> View(Model)
shape = |mode|
	if mode == "rect" {
		el("rect", [attr("id", "sw-rect"), attr("width", "40"), attr("height", "20"), attr("fill", "#03c")], [])
	} else {
		el("circle", [attr("id", "sw-circle"), attr("cx", "10"), attr("cy", "10"), attr("r", "10"), attr("fill", "#03c")], [])
	}

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "add"), Html.on_click(add)], [text("Add")]),
			el("button", [attr("id", "mode"), Html.on_click(|m| { ..m, mode: if (m.mode == "rect") "circle" else "rect" })], [text("Mode")]),
			el("button", [attr("id", "fo"), Html.on_click(|m| { ..m, fo: !m.fo })], [text("Fo")]),
			el("button", [attr("id", "inner"), Html.on_click(|m| { ..m, inner: !m.inner })], [text("Inner")]),
			# The root's static svg: drawn before the fix too.
			el("div", [attr("id", "static"), attr("class", "pic")], [svg([el("path", [attr("id", "static-path"), attr("d", "M0 0h20v20h-20Z"), attr("fill", "#c03")], [])])]),
			# The bug: each items cloned into the svg.
			el("div", [attr("id", "each"), attr("class", "pic")], [svg([Html.each(paths_lens, |p| p.k, path)])]),
			# The app's workaround: one svg per item.
			el("div", [attr("id", "per-item"), attr("class", "pic")], [Html.each(paths_lens, |p| p.k, el("svg", [attr("width", "60px"), attr("height", "20px")], [path]))]),
			# A switch branch cloned into the svg.
			el("div", [attr("id", "switch"), attr("class", "pic")], [svg([Html.switch(|m| m.mode, shape)])]),
			# A foreignObject cloned into the svg (SVG), and a part cloned into it (HTML).
			el(
				"div",
				[attr("id", "fo-box"), attr("class", "pic")],
				[
					svg(
						[
							Html.show(
								|m| m.fo,
								el(
									"foreignObject",
									[attr("id", "fo-el"), attr("x", "0"), attr("y", "0"), attr("width", "100"), attr("height", "20")],
									[
										el("div", [attr("id", "fo-div")], []),
										Html.show(|m| m.inner, el("p", [attr("id", "fo-p")], [text("in")])),
									],
								),
							),
						],
					),
				],
			),
			# MathML: a part cloned into `math` is MathML, one cloned into `mi` HTML.
			el(
				"div",
				[attr("id", "math-box")],
				[
					el(
						"math",
						[],
						[
							Html.show(
								|m| m.fo,
								el("mi", [attr("id", "mi")], [text("x"), Html.show(|m| m.inner, el("span", [attr("id", "mi-span")], [text("y")]))]),
							),
						],
					),
				],
			),
		],
	)
