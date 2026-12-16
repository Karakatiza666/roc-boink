app [Model, main] {
	core: "@CORE@",
	html: "@HTML@",
	pf: platform "@PLATFORM@",
}

import core.App
import core.Ctx
import core.Template
import core.TestHost
import core.View
import Pantry

# A pantry list from a template, Pantry.boink (`boink build` compiles it into .boink/app/Pantry.roc). `ops` is the op
# list of the template; roc-boink-web runs it.
Model : Pantry.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| Pantry.start

view : View(Model)
view = Pantry.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Pantry.ops

expect {
	h = TestHost.start(view, Pantry.start).fire_on("button", 1, "click", "")
	h.lawful() and h.html().contains("total 4")
}
