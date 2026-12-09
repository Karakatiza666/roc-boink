app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text_of]
import core.View
import core.Ctx

# IM2 (tests/blitz/compose/blur.scm): a composition ends when the focus leaves its field. Each
# field writes its text on `input`; the element around it counts its `change` events.
Model : { a : Str, b : Str, changes : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { a: "", b: "", changes: 0 }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("div", [Html.on("change", |_v, m| { ..m, changes: m.changes + 1 })], [el("input", [attr("id", "a"), Html.prop_of("value", |m| m.a), Html.on_input(|v, m| { ..m, a: v })], [])]),
			el("div", [Html.on("change", |_v, m| { ..m, changes: m.changes + 1 })], [el("input", [attr("id", "b"), Html.prop_of("value", |m| m.b), Html.on_input(|v, m| { ..m, b: v })], [])]),
			el("p", [attr("id", "m")], [text_of(|m| "${m.a}|${m.b}|${m.changes.to_str()}")]),
		],
	)
