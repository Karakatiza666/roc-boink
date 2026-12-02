app [Model, init!, ops, view] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Notes

# DF2: bound textareas at their first paint (tests/parity/specs/textarea_mount.scm), on the web
# and Blitz hosts.
Model : Notes.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Notes.init!(flags, ctx)

view : View(Model)
view = Notes.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Notes.ops
