app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import SnippetNames

# roc check of the golden SnippetNames.roc (tests/spec/snippet_names_tpl/SnippetNames.boink, linked; SN1).
Model : SnippetNames.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| SnippetNames.init!(flags, ctx)

view : View(Model)
view = SnippetNames.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = SnippetNames.ops
