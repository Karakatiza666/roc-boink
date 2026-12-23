app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import P

# The hint for a private alias (SCRIPT_MODULE_DESIGN 4.6, 6): from app.roc (`P.Todo`), from a
# parent (`Card.Row` in P.boink) and in the own file (`P.Todo` in P.boink).
Model : P.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 1, todos: [], row: { label: "x" } }

todo : P.Todo
todo = { title: "x" }

view : View(Model)
view = P.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = P.ops
