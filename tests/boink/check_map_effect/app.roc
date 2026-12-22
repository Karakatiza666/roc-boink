app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Search

# boink check maps roc's errors in the `run` of `<boink:effect>` back to the user's text
# (docs/EFFECT_DESIGN.md 6): boink makes the act of the pieces of the file with their map.
Model : Search.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Search.init!(flags, ctx)

view : View(Model)
view = Search.view
