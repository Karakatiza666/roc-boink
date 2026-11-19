app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# A state prop that is not a color (the host would drop it with a check line).
# expect: accepts_box | Dvui.State
import dvui.Dvui
import core.View
import core.Ctx

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = Dvui.window([], [Dvui.button([Dvui.hover(Dvui.radius(2))], [Dvui.text("x")])])
