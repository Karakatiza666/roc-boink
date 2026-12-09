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

# A lens used in a label scope of another field (L2): `done_lens` reads `done`, and the
# scope around its use is `todos`.
Todo : { id : Str, title : Str }

Model : { todos : List(Todo), done : List(Todo) }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { todos: [], done: [] }

done_lens : Lens(Model, List(Todo))
done_lens = Lens.new(|m| m.done, |m, f| { ..m, done: f(m.done) })

view : View(Model)
view = el("ul", [], [scope("todos", each(done_lens, |t| t.id, el("li", [], [text_of(|t| t.title)])))])
