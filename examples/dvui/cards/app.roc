app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Cards

# A component with an `{#await}` as .boink templates on the DVUI platform
# (docs/dvui/TEMPLATES.md, step AW6.3d): Card is used at the root field `home` and in each
# row of `cards`, each use with its own task bound to its own state and prop. cards.txt
# checks the starts, the settles, the hole calls of each step and the render law on the
# headless host.
Model : Cards.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Cards.init!(args, ctx)

view : View(Model)
view = Cards.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Cards.ops
