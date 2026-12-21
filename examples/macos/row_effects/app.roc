app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import RowEffects

# The table row kinds (MAA2, docs/ANIMATION_DESIGN.md 4.7): five plain lists whose rows take
# `in:row_fade`, `row_slide` (its two default directions, and Left and Right), `row_gap`, and a
# slide with `|always`. Its spec counts the effect the table gives each insert and removal, also
# under Reduce Motion, where a slide or a gap is a fade unless `|always`.
Model : RowEffects.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| RowEffects.init!(args, ctx)

view : View(Model)
view = RowEffects.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = RowEffects.ops
