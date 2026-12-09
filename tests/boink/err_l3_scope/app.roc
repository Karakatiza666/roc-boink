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

# A label scope whose label is not a path of the model: `todo` for `todos`.
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], draft: "" }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope("draft", el("input", [on_input(|v, m| { ..m, draft: v })], [])),
			scope("todo", text_of(|m| m.todos.len().to_str())),
		],
	)
