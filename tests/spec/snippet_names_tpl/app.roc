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

# The template app of tests/spec/specs/snippet_names.scm (docs/TEMPLATES_DESIGN.md 4.6,
# SN1): the names of a snippet and of its caller.
Model : SnippetNames.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| SnippetNames.init!(flags, ctx)

view : View(Model)
view = SnippetNames.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = SnippetNames.ops
