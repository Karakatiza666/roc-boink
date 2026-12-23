app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}
import core.App
import core.View
import core.Ctx
import core.Template
import Nest

# The app of tests/spec/specs/loads_nest.scm (LD5).
Model : Nest.Model
main = App.{ init!, view, ops }
init! : Str, Ctx(Model) => Model
init! = |f, c| Nest.init!(f, c)
view : View(Model)
view = Nest.view
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Nest.ops
