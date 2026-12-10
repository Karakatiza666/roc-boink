app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# Batch 2A: a span takes color and font only (a link is Dvui.link).
# expect: accepts_click | Dvui.Span
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.label([], [Dvui.span([Dvui.on_click(|m| { ..m, n: m.n + 1 })], [Dvui.text("x")])])])
