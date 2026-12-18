app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Slots

# Component children (JF7): Slots.boink gives content to the component Card.boink, in its
# `{#if}` and in a slot with a fallback; the second use gives none. The content's holes and
# handlers are those of the app: a write calls only the holes that read it. Run with
# tests/e2e/slots_tpl_test.roc.
Model : Slots.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Slots.init!(flags, ctx)

view : View(Model)
view = Slots.view

# The op list for the ops platform flavors (scripts/roc-build-app.sh).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Slots.ops
