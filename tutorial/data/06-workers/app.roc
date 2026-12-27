app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.Worker
import Page
import Primes

Model : Page.Model

main = App.{ init!, view, ops, jobs: [Worker.entry(Primes.job)] }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Page.init!(args, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
