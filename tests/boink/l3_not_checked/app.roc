app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, each, on_click, on_input, scope, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Labels that boink check cannot read: under an opaque type, and a label that is not a
# string literal. Both are notes, and roc checks the app.
Filter := [All, Active, Done].{
	name : Filter -> Str
	name = |f|
		match f {
			All => "all"
			Active => "active"
			Done => "done"
		}
}

Model : { filter : Filter, draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { filter: All, draft: "" }

field : Str
field = "draft"

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope("filter.kind", text_of(|m| m.filter.name())),
			el("button", [on_click(|m| { ..m, draft: "" }).writes(field)], [text("clear")]),
		],
	)
