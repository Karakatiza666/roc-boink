app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# A checkbox state on a label.
# expect: accepts_check | Dvui.Label
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { on : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { on: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.label([Dvui.checked_of(|m| m.on)], [Dvui.text("x")])])
