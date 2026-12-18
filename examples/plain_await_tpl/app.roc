app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Page

# An `Html.await` in a plain view inside a template (BOINK_CONSOLIDATE AW11): Page.boink
# places the plain view Lookup.roc at `look`; its await settles through the settle of the
# template's `ops`. Run with tests/e2e/plain_await_tpl_test.roc.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
