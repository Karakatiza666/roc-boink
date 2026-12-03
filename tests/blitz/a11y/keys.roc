app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import html.Html exposing [attr, el, text_of]
import core.View
import core.Ctx

# KB10 and KB8 in a real window, with real keys (check.py check_keys). The first of two fields
# with `autofocus` has the focus when the window opens, so the first key goes to it. The arrow
# keys move through the radio group and check the radio button they reach.
Model : { name : Str, size : Str }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", size: "none" }

size = |label| el("input", [attr("type", "radio"), attr("name", "size"), attr("aria-label", label), Html.on("change", |_, m| { ..m, size: label })], [])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("input", [attr("aria-label", "Name"), attr("autofocus", ""), Html.on_input(|v, m| { ..m, name: v })], []),
			el("input", [attr("aria-label", "Other"), attr("autofocus", "")], []),
			size("Small"),
			size("Medium"),
			size("Large"),
			el("p", [], [text_of(|m| "name ${m.name} size ${m.size}")]),
		],
	)
