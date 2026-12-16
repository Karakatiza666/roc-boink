app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Disclose

# The stack disclosure (MAA4a, docs/ANIMATION_DESIGN.md 4.7): a vertical and a horizontal stack
# whose `{#if}` child shows and hides with `in:disclose` and `out:disclose`, the stack's layout
# animated so the neighbours move. Its spec counts the shows, the hides and the neighbours that
# moved, keeps a hidden child until its hide ends, and turns Reduce Motion on.
Model : Disclose.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Disclose.init!(args, ctx)

view : View(Model)
view = Disclose.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Disclose.ops
