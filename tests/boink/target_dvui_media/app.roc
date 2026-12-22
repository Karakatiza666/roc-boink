app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Media

# Media.roc is boink's module of Media.boink for the DVUI target (run.sh). media.txt is its
# scripted run (zig build dvui-tpl).
Model : Media.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Media.init!(args, ctx)

view : View(Model)
view = Media.view
