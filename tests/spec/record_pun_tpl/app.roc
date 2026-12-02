app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import RecordPun

# The template app of tests/spec/specs/record_pun.scm (PN1): a record pun of a template
# name in a handler write.
Model : RecordPun.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| RecordPun.init!(flags, ctx)

view : View(Model)
view = RecordPun.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = RecordPun.ops
