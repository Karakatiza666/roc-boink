app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import SubReply

# The template app of tests/spec/specs/sub_reply.scm (EF0): a subscription with a `ctx`.
Model : SubReply.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| SubReply.init!(flags, ctx)

view : View(Model)
view = SubReply.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = SubReply.ops
