app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# A container prop in a chain on a button.
# expect: accepts_children | Dvui.Button
import dvui.Dvui
import core.View
import core.Ctx

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = Dvui.window([], [Dvui.button([Dvui.pad(8).gap(4)], [Dvui.text("x")])])
