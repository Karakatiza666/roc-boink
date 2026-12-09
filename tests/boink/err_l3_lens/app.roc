app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [el, each, scope, text_of]
import core.View
import core.Lens
import core.Ctx

# A lens whose modifier writes another field than its getter reads (L2): the getter
# reads `todos`, the modifier writes `done`.
Todo : { id : Str, title : Str }

Model : { todos : List(Todo), done : List(Todo) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], done: [] }

todos_lens : Lens(Model, List(Todo))
todos_lens = Lens.new(|m| m.todos, |m, f| { ..m, done: f(m.todos) })

view : View(Model)
view = el("ul", [], [scope("todos", each(todos_lens, |t| t.id, el("li", [], [text_of(|t| t.title)])))])
