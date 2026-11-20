app [Model, init!, view] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/desktop/main.roc",
}

# Batch 3B: suggestions are a text input's.
# expect: accepts_suggest | Dvui.Checkbox
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.checkbox([Dvui.suggest_of(|_| ["a"])], [])])
