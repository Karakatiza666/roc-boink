app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import Keys

# The template app of tests/spec/specs/keys.scm (row KE1): typed key events and the host key
# rule (.tmp/design/keyshape.md 8.1) on the spec runner, the web runner and the Blitz driver.
Model : Keys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Keys.init!(flags, ctx)

view : View(Model)
view = Keys.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = Keys.ops
