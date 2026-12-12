app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# EV8: the pointer events go on a container, a canvas, a plot, a button or a label; not on a
# value widget (a checkbox sends `change`).
# expect: accepts_pointer | Dvui.Checkbox
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.checkbox([Dvui.on_pointer(Down, |_, m| m)], [Dvui.text("x")])])
