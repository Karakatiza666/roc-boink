app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
	valid: "../../../packages/valid/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Form
import core.Template
import Forms

Model : Forms.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { profile: Form.new({ nick: "", bio: "", tier: "a", size: "s", news: Bool.False, dark: Bool.False }), saved: 0 }

view : View(Model)
view = Forms.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Forms.ops
