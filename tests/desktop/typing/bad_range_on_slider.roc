app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# Widgets 3: range_of is a range slider's.
# expect: accepts_range | Dvui.Slider
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.slider(0, 1, [Dvui.range_of(|_| (0, 1))])])
