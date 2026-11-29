app [Model, init!, view] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	ui: "../../packages/ui/main.roc",
	pf: platform "../../platforms/desktop/main.roc",
}

import core.View
import core.Ctx
import Widgets

# The `packages/ui` components on the desktop platform (milestone M5): Widgets.roc, shared
# with the web app (app.roc). The argument gives the table's row count (default 1,000).
# Tests: tests/desktop/m5/ui-*.scm. Run it: `scripts/desktop.sh run examples/widgets/desktop.roc`.
Model : Widgets.Model

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| Widgets.init(U64.from_str(args.trim()) ?? 1000)

view : View(Model)
view = Widgets.view
