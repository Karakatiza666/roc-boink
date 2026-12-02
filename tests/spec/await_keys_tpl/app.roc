app [Model, init!, view, ops] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.View
import core.Ctx
import core.Template
import AwaitKeys

# The template app of tests/spec/specs/await_keys.scm (AK1): the default key of an `{#await}`
# whose task reads a field through a snippet argument or a `{@const}`.
Model : AwaitKeys.Model

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| AwaitKeys.init!(flags, ctx)

view : View(Model)
view = AwaitKeys.view

ops : (U32 -> Ctx(Model)), (U32, View(Model) => {}) -> Template(Model)
ops = AwaitKeys.ops
