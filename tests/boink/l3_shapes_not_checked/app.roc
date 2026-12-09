app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, each, on_click, scope, text, text_of]
import core.View
import core.Lens
import core.Ctx

# Lenses and handler writes that boink check cannot read (L2): a lens of another form,
# a write in a scope it does not follow, a whole list written under item labels (a `map`
# may keep the list), a write of a part it cannot place. Each is a note, and roc checks
# the app.
Todo : { id : Str, title : Str }

Model : { todos : List(Todo), draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], draft: "" }

set_todos : Model, (List(Todo) -> List(Todo)) -> Model
set_todos = |m, f| { ..m, todos: f(m.todos) }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, set_todos)

framed : View(Model) -> View(Model)
framed = |v| el("section", [], [scope("draft", v)])

counter : View({ n : I64 })
counter = el("button", [on_click(|c| { ..c, n: c.n + 1 })], [text("+")])

view : View(Model)
view =
	el(
		"div",
		[],
		[
			scope("todos", each(todos_lens, |t| t.id, el("li", [], [text_of(|t| t.title)]))),
			framed(el("button", [on_click(|m| { ..m, draft: "" })], [text("clear")])),
			el("button", [on_click(|m| { ..m, todos: m.todos.map(|t| { ..t, title: "" }) }).writes("todos.title")], [text("blank")]),
			scope("draft", Html.focus(Lens.new(|_m| { n: 0 }, |m, _c| m), counter)),
		],
	)
