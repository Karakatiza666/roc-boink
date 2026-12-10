app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# A slider event on a button.
# expect: accepts_slide | Dvui.Button
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : F64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0 }

view : View(Model)
view = Dvui.window([], [Dvui.button([Dvui.on_slide(|v, m| { ..m, n: v })], [Dvui.text("x")])])
