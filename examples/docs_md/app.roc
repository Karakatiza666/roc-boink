app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Docs

# Pages in markdown (PL2): Intro.md, Guide.md and Counter.md are not `.boink` files. The
# markdown plugin of Build.roc (plugins/markdown) claims `.md` files and gives boink their
# template text, so each page is a component of Docs.boink. Its front matter is the record
# `meta` of its module and its headings are the list `headings`, which DocPage.boink shows
# as links. Run with tests/e2e/docs_md_test.roc.
Model : Docs.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Docs.init!(flags, ctx)

view : View(Model)
view = Docs.view

# The op list for the ops platform flavors (scripts/roc-build-app.sh).
ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Docs.ops
