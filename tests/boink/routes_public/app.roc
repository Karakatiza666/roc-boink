app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Routes
import RoutesPage

# A page with only `<script public>` (docs/SCRIPT_MODULE_DESIGN.md 4.3): boink writes
# `Tone : RoutesPage.Tone` at the top level, so the markup names `Tone` bare.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

expect TestHost.start(view, Routes.start("/\n0\n")).html().contains("<main id=\"index\">hi</main>")

# Another file names the public type of the page.
expect RoutesPage.Tone.word(Lo) == "lo"
