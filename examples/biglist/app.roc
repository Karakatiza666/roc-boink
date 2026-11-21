app [Model, init!, view] {
	pf: platform "../../platforms/shpadoinkle/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import BigList
import "tw.css" as tw : Str

# A list of 100,000 rows that mounts only what its box shows (`Html.each_window`,
# docs/gpu/blitz-design.md 8.4): BigList.roc, shared with the desktop app (desktop.roc).
# The flags give the row count ("" for 100,000). Tests: tests/e2e/biglist_test.roc.
Model : BigList.Model

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| BigList.init(U64.from_str(flags) ?? 100000, Bool.False)

view : View(Model)
view = BigList.view(tw)
