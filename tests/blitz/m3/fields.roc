app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx

# Controlled fields on Blitz (refused.scm: a refused edit does not stay in the field;
# undo.scm: undo and redo). Each field has its own rule:
# in, ta: the model takes the text. up: upper-cases it. no: refuses a text with an x. keep: the
# handler around it refuses an x and an empty text (the field keeps them: rule B). pair: an edit
# of it also writes `in`. late: only `change` takes the text. free: no value hole. F2 in a
# field writes "EXT" to `in` and `ta` from elsewhere, F3 clears `in`, F4 removes or mounts `in`,
# F8 locks the boxes (a checkbox with `change`, one with `click`, and radios): they refuse every
# change then.
Model : {
	a : Str,
	t : Str,
	u : Str,
	r : Str,
	k : Str,
	p : Str,
	l : Str,
	f : Str,
	n : I64,
	shown : Bool,
	locked : Bool,
	box : Bool,
	box2 : Bool,
	pick : Str,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	a: "",
	t: "",
	u: "",
	r: "",
	k: "",
	p: "",
	l: "",
	f: "",
	n: 0,
	shown: True,
	locked: False,
	box: False,
	box2: False,
	pick: "r1",
}

keys : Str, Model -> Model
keys = |k, m|
	match k {
		"F2" => { ..m, a: "EXT", t: "EXT" }
		"F3" => { ..m, a: "" }
		"F4" => { ..m, shown: !m.shown }
		"F8" => { ..m, locked: !m.locked }
		_ => m
	}

css : Str
css =
	\\body { margin: 0; font-size: 14px; line-height: 20px; }
	\\div { padding: 4px; }

view : View(Model)
view =
	el(
		"div",
		[Html.on_key(|e, m| keys(e.key, m))],
		[
			el("style", [], [text(css)]),
			el(
				"div",
				[],
				[
					Html.show(
						|m| m.shown,
						el("input", [attr("id", "in"), Html.prop_of("value", |m| m.a), Html.on_input(|v, m| { ..m, a: v })], []),
					),
				],
			),
			el("div", [], [el("textarea", [attr("id", "ta"), Html.prop_of("value", |m| m.t), Html.on_input(|v, m| { ..m, t: v })], [])]),
			el("div", [], [el("input", [attr("id", "up"), Html.prop_of("value", |m| m.u), Html.on_input(|v, m| { ..m, u: v.with_ascii_uppercased() })], [])]),
			el(
				"div",
				[],
				[
					el("input", [attr("id", "no"), Html.prop_of("value", |m| m.r), Html.on_input(|v, m| { ..m, n: m.n + 1, r: if (v.contains("x")) m.r else v })], []),
				],
			),
			# The handler is on the element around the textarea.
			el(
				"div",
				[Html.on("input", |v, m| if (v.contains("x")) m else { ..m, k: if (v == "") m.k else v })],
				[el("textarea", [attr("id", "keep"), Html.prop_of("value", |m| m.k)], [])],
			),
			el("div", [], [el("input", [attr("id", "pair"), Html.prop_of("value", |m| m.p), Html.on_input(|v, m| { ..m, p: v, a: "PAIR" })], [])]),
			el("div", [], [el("input", [attr("id", "late"), Html.prop_of("value", |m| m.l), Html.on("change", |v, m| if (v.contains("x")) m else { ..m, l: v })], [])]),
			el("div", [], [el("input", [attr("id", "free"), Html.on_input(|v, m| { ..m, f: v })], [])]),
			el("div", [], [el("input", [attr("id", "box"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.box), Html.on("change", |v, m| if (m.locked) m else { ..m, box: v == "true" })], [])]),
			el("div", [], [el("input", [attr("id", "box2"), attr("type", "checkbox"), Html.bool_of("checked", |m| m.box2), Html.on_click(|m| if (m.locked) m else { ..m, box2: !m.box2 })], [])]),
			el("div", [], [el("input", [attr("id", "box3"), attr("type", "checkbox")], [])]),
			el("div", [], [radio("r1"), radio("r2"), radio("r3")]),
			el("p", [attr("id", "model")], [text_of(|m| "${m.a}|${m.t}|${m.u}|${m.r}|${m.k}|${m.n.to_str()}")]),
			el("p", [attr("id", "rest")], [text_of(|m| "${m.l}|${m.f}|${m.pick}")]),
		],
	)

radio : Str -> View(Model)
radio = |c|
	el("input", [attr("id", c), attr("type", "radio"), attr("name", "pick"), Html.bool_of("checked", |m| m.pick == c), Html.on("change", |_v, m| if (m.locked) m else { ..m, pick: c })], [])
