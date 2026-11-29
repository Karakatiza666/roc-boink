app [Model, init!, view] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/desktop/main.roc",
}

import core.View
import core.Ctx
import BigList
import "tw.css" as tw : Str

# The list of app.roc on the desktop platform (milestone M5): 100,000 rows, culled by the
# engine (`Html.each_window`), so Blitz lays out only the rows its box shows. The argument
# gives the row count, and `plain` mounts every row (no culling: the measurement's baseline). Tests: tests/desktop/m5/biglist*.scm.
# Run it: `scripts/desktop.sh run examples/biglist/desktop.roc`.
Model : BigList.Model

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| {
	words = args.split_on(" ").keep_if(|w| w != "")
	n = words.keep_oks(|w| U64.from_str(w)).first() ?? 100000
	BigList.init(n, words.contains("plain"))
}

view : View(Model)
view = BigList.view(tw)
