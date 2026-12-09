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

# Correct labels: nested scopes, relative and root paths, item paths, a scope that
# names a label of the scope around it, a record in a record.
Todo : { id : Str, title : Str, done : Bool, tags : List(Str) }

Settings : { theme : { dark : Bool, accent : Str }, lang : Str }

Model : { todos : List(Todo), draft : Str, settings : Settings }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], draft: "", settings: { theme: { dark: False, accent: "blue" }, lang: "en" } }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

tags_lens : Lens(Todo, List(Str))
tags_lens = Lens.new(|t| t.tags, |t, f| { ..t, tags: f(t.tags) })

item : View(Todo)
item =
	el(
		"li",
		[on_click(|t| { ..t, done: !t.done }).writes("[].done")],
		[text_of(|t| t.title), scope("[].tags", each(tags_lens, |s| s, el("b", [], [text_of(|s| s)])))],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope("draft", el("input", [on_input(|v, m| { ..m, draft: v }).writes("draft /todos")], [])),
			scope("todos", el("ul", [], [scope("todos", each(todos_lens, |t| t.id, item))])),
			scope("settings", scope("theme", scope("dark", text_of(|m| if m.settings.theme.dark "dark" else "light")))),
			scope("settings.theme.accent /settings.lang", text_of(|m| m.settings.lang)),
		],
	)
