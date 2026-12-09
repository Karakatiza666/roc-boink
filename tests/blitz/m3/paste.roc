app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text_of]
import core.View
import core.Ctx

# A paste into each type of text field, and an IME composition over a selection, on a real
# Blitz document (paste.scm; Blitz patch 0059). Each field's model follows its `input`
# events; `inputs` counts them.
Model : {
	text : Str,
	search : Str,
	password : Str,
	email : Str,
	tel : Str,
	url : Str,
	number : Str,
	ta : Str,
	inputs : U64,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { text: "", search: "", password: "", email: "", tel: "", url: "", number: "", ta: "", inputs: 0 }

# A field whose id is its type (a textarea: "ta")
field : Str, Str, (Model -> Str), (Str, Model -> Model) -> View(Model)
field = |tag, id, value, set| {
	typed = if tag == "input" [attr("type", id)] else []
	el(
		tag,
		[attr("id", id), Html.prop_of("value", value), Html.on_input(|v, m| { ..set(v, m), inputs: m.inputs + 1 })].concat(typed),
		[],
	)
}

view : View(Model)
view =
	el(
		"div",
		[attr("id", "paste")],
		[
			field("input", "text", |m| m.text, |v, m| { ..m, text: v }),
			field("input", "search", |m| m.search, |v, m| { ..m, search: v }),
			field("input", "password", |m| m.password, |v, m| { ..m, password: v }),
			field("input", "email", |m| m.email, |v, m| { ..m, email: v }),
			field("input", "tel", |m| m.tel, |v, m| { ..m, tel: v }),
			field("input", "url", |m| m.url, |v, m| { ..m, url: v }),
			field("input", "number", |m| m.number, |v, m| { ..m, number: v }),
			field("textarea", "ta", |m| m.ta, |v, m| { ..m, ta: v }),
			el("p", [attr("id", "inputs")], [text_of(|m| m.inputs.to_str())]),
		],
	)
