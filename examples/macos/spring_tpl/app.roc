app [Model, main] {
	core: "../../../packages/core/main.roc",
	macos: "../../../packages/macos/main.roc",
	pf: platform "../../../platforms/macos/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Spring

# The spring timing (MAA4b, docs/ANIMATION_DESIGN.md 4.7): a card that flies in and out with a
# `CASpringAnimation` (`Spring` timing), which overshoots and settles; its spec samples the
# spring under the fake clock, counts the spring plays and turns Reduce Motion on.
Model : Spring.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Spring.init!(args, ctx)

view : View(Model)
view = Spring.view

# The view as template ops: the macOS platform takes them (decision D7).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Spring.ops
