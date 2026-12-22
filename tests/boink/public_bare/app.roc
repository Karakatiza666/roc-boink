app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Bare

# roc check and roc test of the golden Bare.roc (docs/SCRIPT_MODULE_DESIGN.md 4.2, 4.3).
Model : Bare.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Bare.init!(flags, ctx)

view : View(Model)
view = Bare.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Bare.ops

# Another file names the public types and values.
expect Bare.limit == 5
expect TestHost.start(view, { n: 1, todos: [], level: Bare.Level.Hi }).html() == "<main><button>1</button><p>high</p></main>"
