app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text, text_of]
import core.View
import core.Ctx

# XS1d (scripts/blitz.sh unit, `names`): a tag name, an attribute name and its value that come
# from the model, here the process arguments, "TAG|NAME|VALUE" (the XS1 (f) probe's app).
# "TAG|NAME|VALUE|hole" puts a text hole in the element in place of the text. `#swap` goes to
# a plain element, so the payload's nodes are removed.
Model : { key : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { key: args }

part : Str -> View(Model)
part = |k| {
	f = k.split_on("|")
	child = if (f.get(3) ?? "") == "hole" text_of(|m| m.key) else text("t")
	el(f.get(0) ?? "div", [attr(f.get(1) ?? "title", f.get(2) ?? "v")], [child])
}

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("button", [attr("id", "swap"), on_click(|_| { key: "div|title|v" })], [text("swap")]),
			el("span", [attr("id", "key")], [text_of(|m| m.key)]),
			Html.switch(|m| m.key, part),
		],
	)
