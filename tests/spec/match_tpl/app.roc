app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Lists

# The web twin of tests/spec/specs/match.scm (JF5, docs/TEMPLATES_DESIGN.md): `{#match}`.
Model : Lists.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Lists.init!(flags, ctx)

view : View(Model)
view = Lists.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Lists.ops
