app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import Jobs
import "note.txt" as note : Str

# boink check maps roc's report on the staged copy back (docs/TEMPLATES_DESIGN.md 5.9):
# a hole of the template (Jobs.boink), the static `value` that a `bind:group` reads,
# code boink wrote for `bind:checked`, and this file, which also reads note.txt through
# its import path.
Model : Jobs.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Jobs.init!(flags, ctx, note)

view : View(Model)
view = Jobs.view
