app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Sheet

# boink check maps roc's errors in a static directive back to Sheet.boink (docs/BOINK_SCHEMA.md
# 12): a kind that Anim.roc does not have, at the kind, and a value of the wrong type, at the
# value. The call is in the view and in the op list, so roc reports each one two times.
Model : Sheet.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Sheet.init!(flags, ctx)

view : View(Model)
view = Sheet.view
