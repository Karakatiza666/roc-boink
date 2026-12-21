app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Fns

# VIEW KEY (docs/RENDER_VALUE_DESIGN.md 9, D9): a `{@render e}` with no `key=` keeps the values `e`
# reads; `fmt` is a function, which has no `is_eq`. boink check gives the title and the hint of the note.
Model : Fns.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Fns.init!(flags, ctx)

view : View(Model)
view = Fns.view
