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

# Two JS effects: `Words`, one call that JS answers with no npm package, and `Notes`, a store in
# IndexedDB whose handle lives for the whole app. Their JS is Words.js and Notes.js beside them.
# The specs in specs/ run with `boink test --specs-only` on the native host.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
