app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# Batch 2A: on_dismiss is an overlay's (dialog, popover, expander), not a button's.
# expect: accepts_overlay | Dvui.Button
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.button([Dvui.on_dismiss(|m| { ..m, open: Bool.False })], [Dvui.text("x")])])
