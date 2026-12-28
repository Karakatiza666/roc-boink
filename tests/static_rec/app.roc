app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import core.View
import Page

# The exported page of tests/e2e/static_rec.mjs: the templates of tests/boink/warn_clean_rec_outer,
# recursive snippets inside `{#each}`, which scripts/static-web.sh copies next to this file.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops = Page.ops
