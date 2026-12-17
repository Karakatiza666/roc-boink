app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/blitz/main.roc",
}

import core.App
import core.View
import core.Ctx
import BigListWindow
import "tw.css" as tw : Str

# The list of app.roc on the Blitz platform (milestone M5): 100,000 rows, culled by the
# engine (`Html.each_window`), so Blitz lays out only the rows its box shows. The argument
# gives the row count, and `plain` mounts every row (no culling: the measurement's baseline). Tests: tests/blitz/m5/biglist*.scm.
# Run it: `scripts/blitz.sh run examples/biglist/blitz.roc`.
Model : BigListWindow.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	words = args.split_on(" ").keep_if(|w| w != "")
	n = words.keep_oks(|w| U64.from_str(w)).first() ?? 100000
	BigListWindow.init(n, words.contains("plain"))
}

view : View(Model)
view = BigListWindow.view(tw)
