app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template exposing [Block]
import RecordPun

# The template app of tests/spec/specs/record_pun.scm (PN1): a record pun of a template
# name in a handler write.
Model : RecordPun.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| RecordPun.init!(flags, ctx)

view : View(Model)
view = RecordPun.view

ops : (Block -> Ctx(Model)), (Block, View(Model) => {}) -> Template(Model)
ops = RecordPun.ops
