app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Rows

# Item tasks as a .boink template on the DVUI platform (docs/dvui/TEMPLATES.md, step AW9.3):
# an `{#await}` in each row of an `{#each}` whose task reads the row, and a nested one in
# its `{:then}` part. rows.txt checks the starts, the settles, the hole calls of each step
# and the render law on the headless host.
Model : Rows.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Rows.init!(args, ctx)

view : View(Model)
view = Rows.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Rows.ops
