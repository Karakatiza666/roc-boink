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

# A write label that is not a path: `[].titel` in the items of `todos` (the scope
# of the place that uses `item`).
Todo : { id : Str, title : Str, done : Bool }

Model : { todos : List(Todo), draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], draft: "" }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, todos: f(m.todos) })

item : View(Todo)
item = el("li", [on_click(|t| { ..t, title: "" }).writes("[].titel")], [text_of(|t| t.title)])

view : View(Model)
view = el("ul", [], [scope("todos", each(todos_lens, |t| t.id, item))])
