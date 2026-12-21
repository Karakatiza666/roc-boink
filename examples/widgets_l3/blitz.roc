app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/blitz/main.roc",
	ui: "../../packages/ui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Widgets

# The `packages/ui` components on the Blitz platform (milestone M5): Widgets.roc, shared
# with the web app (app.roc). The argument gives the table's row count (default 1,000).
# Tests: tests/blitz/m5/ui-*.scm. Run it: `scripts/blitz.sh run examples/widgets_l3/blitz.roc`.
Model : Widgets.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| Widgets.init(U64.from_str(args.trim()) ?? 1000)

view : View(Model)
view = Widgets.view
