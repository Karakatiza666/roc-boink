app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Sheet

# boink check maps roc's errors in a built-in kind's options back to Sheet.boink
# (docs/ANIMATION_DESIGN.md 8.5): `in:fade={{ duration: 200 }}` and `out:slide` pass, a value
# of the wrong type for a field of `fly` is an error at the value. The call is in the view
# and in the op list, so roc reports it two times.
Model : Sheet.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Sheet.init!(flags, ctx)

view : View(Model)
view = Sheet.view
