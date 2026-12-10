app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# Batch 3B: style_of needs a box (a span has none).
# expect: accepts_box | Dvui.Span
import core.App
import dvui.Dvui
import dvui.Style
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.label([], [Dvui.span([Dvui.style_of(|_| Style.new)], [Dvui.text("x")])])])
