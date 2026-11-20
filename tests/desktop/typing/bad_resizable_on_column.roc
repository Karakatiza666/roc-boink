app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# Widgets 3: resizable columns are a table's.
# expect: accepts_columns | Dvui.Container
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.column([Dvui.resizable({})], [])])
