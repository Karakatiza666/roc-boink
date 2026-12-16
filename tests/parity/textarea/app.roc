app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Notes

# DF2: bound textareas at their first paint (tests/parity/specs/textarea_mount.scm), on the web
# and Blitz hosts.
Model : Notes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Notes.init!(flags, ctx)

view : View(Model)
view = Notes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Notes.ops
