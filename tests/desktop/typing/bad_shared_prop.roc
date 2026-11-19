app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# One prop value on two widget kinds (share a `Style` instead).
# expect: Dvui.Container | Dvui.Button
import dvui.Dvui
import core.View
import core.Ctx

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

shared = Dvui.pad(16).radius(8)

view : View(Model)
view = Dvui.window([], [Dvui.column([shared], [Dvui.button([shared], [])])])
