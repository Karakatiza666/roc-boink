app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Forms

# JF1: a `<select bind:value>` over `{#each}` options (tests/parity/specs/select_each.scm, web
# only: Blitz has no select, DF1) and a radio group written with today's forms, a `checked`
# hole and a `change` handler on each radio (radio_checked.scm, web and Blitz), and `bind:group`
# on a radio group and a checkbox group (bind_group.scm, web and Blitz; DF4).
Model : Forms.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Forms.init!(flags, ctx)

view : View(Model)
view = Forms.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Forms.ops
