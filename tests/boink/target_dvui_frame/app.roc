app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Frame

# Frame.roc is boink's module of Frame.boink for the DVUI target (run.sh). frame.txt is its
# scripted run (zig build dvui-tpl); tests/dvui/scripts/timeline.scm runs it on spec-dvui.
Model : Frame.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Frame.init!(args, ctx)

view : View(Model)
view = Frame.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Frame.ops
