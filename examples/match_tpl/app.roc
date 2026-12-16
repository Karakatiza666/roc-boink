app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Match

# `{#match}` in a template (JF5, docs/TEMPLATES_DESIGN.md): a case change, writes of payload
# names, and a list of 1,000 rows in a payload with `bind:checked` and `drop`. Run with
# tests/e2e/match_tpl_test.roc.

Model : Match.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Match.init!(flags, ctx)

view : View(Model)
view = Match.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Match.ops
