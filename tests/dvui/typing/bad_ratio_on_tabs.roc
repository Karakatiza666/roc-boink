app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# Batch 2A: ratio_of is a split's.
# expect: accepts_split | Dvui.Tabs
import core.App
import dvui.Dvui
import core.View
import core.Ctx

Model : { n : I64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { n: 0, open: Bool.False }

view : View(Model)
view = Dvui.window([], [Dvui.tabs([Dvui.ratio_of(|_| 0.5)], |_| "a", |_, m| m, [{ key: "a", title: "A", content: Dvui.text("a") }])])
