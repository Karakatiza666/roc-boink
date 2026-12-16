app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Swaps

# The content swap (MAA3, docs/ANIMATION_DESIGN.md 4.7): six stacks whose `{#if}` branches swap
# with `transition:swap`, one kind each (`Fade`, `Push`, `MoveIn`, `Reveal`, a push with `|always`,
# and a push from the top), and a stack whose `{#if}` has no `{:else}`, so a flip only inserts or only removes.
# Its spec counts the CATransition each swap plays, also under Reduce Motion, where a push, a
# move-in or a reveal is a fade unless `|always`.
Model : Swaps.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Swaps.init!(args, ctx)

view : View(Model)
view = Swaps.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Swaps.ops
