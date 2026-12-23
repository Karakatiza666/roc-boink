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
import P as Q
import Other
import Card

# The hint for a name that is private in its file (SCRIPT_MODULE_DESIGN 4.6).
Model : P.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: P.hidden + Q.hidden }

todo : P.Todo
todo = { title: "x" }

tone : P.Tone
tone = Hi

first = Card.init

view : View(Model)
view = P.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = P.ops
