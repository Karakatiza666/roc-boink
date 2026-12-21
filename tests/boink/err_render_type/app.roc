app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Rows

# RENDER TYPE (docs/RENDER_VALUE_DESIGN.md 9, D9): `{@render e}` in an item takes a view with no
# state; `e` here is a `View(Model)`. boink check gives Roc's report with the hint of the note.
Model : Rows.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Rows.init!(flags, ctx)

view : View(Model)
view = Rows.view
