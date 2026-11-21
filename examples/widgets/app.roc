app [Model, init!, view] {
	pf: platform "../../platforms/shpadoinkle/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	ui: "../../packages/ui/main.roc",
}

import core.View
import core.Ctx
import Widgets

# The `packages/ui` components on the web (milestone M5 of the desktop platform): Widgets.roc,
# shared with desktop.roc. The flags give the table's row count ("" for 1,000).
# Tests: tests/e2e/widgets_test.roc.
Model : Widgets.Model

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| Widgets.init(U64.from_str(flags) ?? 1000)

view : View(Model)
view = Widgets.view
