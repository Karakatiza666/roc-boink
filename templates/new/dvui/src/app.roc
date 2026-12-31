app [Model, main] {
	pf: platform "{{roc-boink-dvui-platform}}",
	core: "{{roc-boink-core}}",
	dvui: "{{roc-boink-dvui}}",
}

import core.App
import core.View
import core.Ctx
import core.Template
import /lib/components/Counter

# A counter from a template: boink compiles Counter.boink to the module Counter.
Model : Counter.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Counter.init!(args, ctx)

view : View(Model)
view = Counter.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Counter.ops
