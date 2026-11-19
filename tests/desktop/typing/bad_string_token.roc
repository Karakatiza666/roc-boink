app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# A theme token as a string (the old `Token("primary")`).
# expect: string literal
import dvui.Dvui
import core.View
import core.Ctx

Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = Dvui.window([], [Dvui.column([Dvui.bg(Token("primary"))], [])])
