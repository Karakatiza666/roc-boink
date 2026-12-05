app [Model, init!, view, ops] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import Match

# `{#match}` in a template (JF5, docs/TEMPLATES_DESIGN.md): a case change, writes of payload
# names, and a list of 1,000 rows in a payload with `bind:checked` and `drop`. Run with
# tests/e2e/match_tpl_test.roc.

Model : Match.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Match.init!(flags, ctx)

view : View(Model)
view = Match.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = Match.ops
