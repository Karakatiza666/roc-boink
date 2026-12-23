app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import P
import Card

# A load that another file names gets LOAD EXPORT, not the hint to make it public.
Model : P.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 1 }

from_roc = Card.team

view : View(Model)
view = P.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = P.ops
