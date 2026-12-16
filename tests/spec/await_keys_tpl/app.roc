app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import AwaitKeys

# The template app of tests/spec/specs/await_keys.scm (AK1): the default key of an `{#await}`
# whose task reads a field through a snippet argument or a `{@const}`.
Model : AwaitKeys.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| AwaitKeys.init!(flags, ctx)

view : View(Model)
view = AwaitKeys.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = AwaitKeys.ops
