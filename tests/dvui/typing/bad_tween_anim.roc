app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# dvui.Tween (E8b): an html.Anim is not a Tween (a distinct nominal type).
# expect: type mismatch | Anim.fade | Tween
import core.App
import dvui.Dvui
import dvui.Prop
import dvui.Tween
import html.Anim
import core.View
import core.Ctx

Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = Dvui.window([], [Dvui.column([Prop.one(Tween.intro(Anim.fade({})))], [])])
