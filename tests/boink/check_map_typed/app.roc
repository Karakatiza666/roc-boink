app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import core.View
import core.Ctx
import Sheet

# boink check maps roc's errors in a typed DVUI attribute (A+, T7) back to Sheet.boink: a
# number where `width` takes a `Style.Size`, and a `Str` where `font_size` takes a `U32`.
Model : Sheet.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { size: "24" }

view : View(Model)
view = Sheet.view
