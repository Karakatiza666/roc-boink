app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# dvui.Tween (E8b): a misspelled Frame field is a type mismatch at the argument.
# expect: type mismatch | alpa | Tween.Between
import core.App
import dvui.Dvui
import dvui.Prop
import dvui.Tween
import core.View
import core.Ctx

Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = Dvui.window([], [Dvui.column([Prop.one(Tween.intro(Tween.between({ closed: { alpa: 0 } })))], [])])
