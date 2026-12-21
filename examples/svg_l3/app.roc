app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, attr_of, class, class_of, each, el, focus, on_click, on_input, prop_of, scope, show, style_of, switch, text, text_of]
import core.View
import core.Lens
import core.Ctx

# SVG and MathML parts (docs 6.4). The top node of each part below is in an
# `svg` or `math` element of its parent template: an `each` of circles and of
# `g` groups, a `show` of a path and of a gradient, a `switch` of shapes, a
# rect in a label scope with a `focus`. A `foreignObject` holds HTML again, also in a `show`.
# An `mtext` holds HTML. The page holds the static render (hydration, docs 6.5); `?nohydrate` clones.
Point : { id : Str, x : I64, y : I64, r : I64 }

Model : { points : List(Point), next : U64, line : Bool, grad : Bool, shape : Str, name : Str, a : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { points: [0, 1, 2].map(new_point), next: 3, line: True, grad: True, shape: "circle", name: "Ada", a: 0 }

new_point : U64 -> Point
new_point = |i| {
	n = i.to_i64_wrap()
	{ id: "p${i.to_str()}", x: 20 + n * 40, y: 30 + (n % 3) * 20, r: 5 }
}

points_lens : Lens(Model, List(Point))
points_lens = Lens.new(|m| m.points, |m, f| { ..m, points: f(m.points) })

a_lens : Lens(Model, I64)
a_lens = Lens.new(|m| m.a, |m, f| { ..m, a: f(m.a) })

# A circle with attribute holes, a class hole, a style hole and a click handler.
dot : View(Point)
dot =
	el(
		"circle",
		[
			class_of(|p| if (p.r > 5) "pt big" else "pt"),
			attr_of("cx", |p| p.x.to_str()),
			attr_of("cy", |p| p.y.to_str()),
			attr_of("r", |p| p.r.to_str()),
			style_of("fill", |p| if (p.r > 5) "red" else "steelblue"),
			on_click(|p| { ..p, r: p.r + 2 }),
		],
		[],
	)

# A group with a text label.
label : View(Point)
label = el("g", [class("label"), attr_of("transform", |p| "translate(${p.x.to_str()},${(p.y - 8).to_str()})")], [el("text", [attr("font-size", "8")], [text_of(|p| p.id)])])

path_of : List(Point) -> Str
path_of = |ps| ps.fold("", |acc, p| "${acc}${if (acc == "") "M" else " L"}${p.x.to_str()} ${p.y.to_str()}")

next_shape : Model -> Model
next_shape = |m| { ..m, shape: if (m.shape == "circle") "rect" else if (m.shape == "rect") "ellipse" else "circle" }

# A rect with a property hole: `width` of an SVG element is read-only as a property.
shape : Str -> View(Model)
shape = |key|
	if key == "circle" {
		el("circle", [attr("id", "shape"), attr("cx", "170"), attr("cy", "20"), attr("r", "10"), on_click(next_shape)], [])
	} else if key == "rect" {
		el("rect", [attr("id", "shape"), attr("x", "160"), attr("y", "10"), prop_of("width", |m| (m.a + 20).to_str()), attr("height", "20"), on_click(next_shape)], [])
	} else {
		el("ellipse", [attr("id", "shape"), attr("cx", "170"), attr("cy", "20"), attr("rx", "15"), attr("ry", "8"), on_click(next_shape)], [])
	}

view : View(Model)
view =
	el(
		"div",
		[attr("id", "top")],
		[
			el("button", [attr("id", "add"), on_click(|m| { ..m, points: m.points.append(new_point(m.next)), next: m.next + 1 })], [text("add")]),
			el("button", [attr("id", "line"), on_click(|m| { ..m, line: !m.line })], [text("line")]),
			el("button", [attr("id", "grad"), on_click(|m| { ..m, grad: !m.grad })], [text("grad")]),
			el(
				"svg",
				[attr("id", "chart"), attr("viewBox", "0 0 200 150"), attr("width", "400"), attr("height", "300")],
				[
					el("defs", [], [show(|m| m.grad, el("linearGradient", [attr("id", "fade")], [el("stop", [attr("offset", "0"), attr("stop-color", "blue")], [])]))]),
					show(|m| m.line, el("path", [attr("id", "path"), attr("pathLength", "100"), attr("stroke", "black"), attr("fill", "none"), attr_of("d", |m| path_of(m.points))], [])),
					scope("points", each(points_lens, |p| p.id, dot)),
					scope("points", each(points_lens, |p| p.id, label)),
					switch(|m| m.shape, shape),
					scope("a", focus(a_lens, el("rect", [attr("id", "keyed"), attr("x", "0"), attr("y", "90"), attr_of("width", |n| (10 + n * 5).to_str()), attr("height", "10"), on_click(|n| n + 1)], []))),
					el("text", [attr("id", "name"), attr("x", "100"), attr("y", "95")], [text_of(|m| m.name)]),
					el(
						"foreignObject",
						[attr("x", "0"), attr("y", "105"), attr("width", "200"), attr("height", "40")],
						[
							el("input", [attr("id", "fo-input"), prop_of("value", |m| m.name), on_input(|v, m| { ..m, name: v }).writes("name")], []),
							show(|m| m.name != "", el("span", [attr("id", "fo-span")], [text_of(|m| m.name)])),
						],
					),
				],
			),
			el("math", [attr("id", "eq")], [el("mrow", [], [scope("points", each(points_lens, |p| p.id, el("mi", [], [text_of(|p| p.id)]))), el("mtext", [], [el("b", [], [text("sum")])])])]),
		],
	)
