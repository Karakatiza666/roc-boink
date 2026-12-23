app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}
import core.App
import core.View
import core.Ctx
import core.Template
import Loads
Model : Loads.Model
main = App.{ init!, view, ops }
init! : Str, Ctx(Model) => Model
init! = |f, c| Loads.init!(f, c)
view : View(Model)
view = Loads.view
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Loads.ops
