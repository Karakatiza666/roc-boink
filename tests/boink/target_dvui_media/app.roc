app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Media

# Media.roc is boink's module of Media.boink for the DVUI target (run.sh). media.txt is its
# scripted run (zig build dvui-tpl).
Model : Media.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Media.init!(args, ctx)

view : View(Model)
view = Media.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Media.ops
