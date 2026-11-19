app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# A click on a label (the host sends clicks from buttons and containers only).
# expect: accepts_click | Dvui.Label
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0 }

view : View(Model)
view = Dvui.window([], [Dvui.label([Dvui.on_click(|m| { n: m.n + 1 })], [Dvui.text("x")])])
