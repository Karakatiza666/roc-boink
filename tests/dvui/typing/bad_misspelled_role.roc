app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# A misspelled theme role.
# expect: Primry
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = Dvui.window([], [Dvui.column([Dvui.bg(Token(Primry))], [])])
