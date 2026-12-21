app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
	ui: "../../packages/ui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Widgets

# The `packages/ui` components on the web (milestone M5 of the Blitz platform): Widgets.roc,
# shared with blitz.roc. The flags give the table's row count ("" for 1,000).
# Tests: examples/widgets_l3/specs/widgets.scm.
Model : Widgets.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| Widgets.init(U64.from_str(flags) ?? 1000)

view : View(Model)
view = Widgets.view
