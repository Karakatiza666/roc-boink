app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# Batch 3B: fit is an image's.
# expect: accepts_fit | Dvui.Label
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.label([Dvui.fit(Cover)], [Dvui.text("x")])])
