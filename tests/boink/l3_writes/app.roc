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

# Handlers whose record updates boink check reads (L2): each written field is under the
# handler's `.writes(...)` labels, or under the label scope around a handler with no
# labels. A nested update, an item write, a root write from a scope, a write in a branch.
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str, settings : { lang : Str, size : I64 } }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], draft: "", settings: { lang: "en", size: 12 } }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

item : View(Todo)
item = el("li", [on_click(|t| { ..t, done: !t.done }).writes("[].done")], [text_of(|t| t.title)])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope("draft", el("input", [on_input(|v, m| { ..m, draft: v })], [])),
			scope("draft", el("button", [on_click(|m| if m.draft == "" m else { ..m, draft: "", todos: m.todos.append({ id: m.draft, title: m.draft, done: False }) }).writes("draft /todos")], [text("add")])),
			el("button", [on_click(|m| { ..m, settings: { ..m.settings, size: m.settings.size + 1 } }).writes("settings.size")], [text("bigger")]),
			scope("todos", el("ul", [], [each(todos_lens, |t| t.id, item)])),
		],
	)
