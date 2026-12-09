app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Calc

# A keyboard calculator from a template: Calc.boink, compiled by boink (zig/boink/)
# to Calc.roc next to it. One keydown handler on the root decides by the key which
# fields it writes; the keypad buttons do the same with one click handler each.
# tests/e2e/calc_tpl_test.roc counts the hole calls of each key.
Model : Calc.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Calc.init!(flags, ctx)

view : View(Model)
view = Calc.view

# The op list for the release-ops platform flavor (scripts/roc-build-app.sh).
ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Calc.ops
