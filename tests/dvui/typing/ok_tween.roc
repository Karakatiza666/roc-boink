app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# The positive case of dvui.Tween (E8b): every built-in and attach function on a widget
# through Prop.one. The host does not play them before E8c.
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
view =
	Dvui.window(
		[],
		[
			Dvui.column(
				[
					Prop.one(Tween.intro(Tween.fly({ y: 20, easing: OutBack }))),
					Prop.one(Tween.outro(Tween.slide({ axis: X }).global())),
					Prop.one(Tween.transition(Tween.between({ closed: { alpha: 0, dx: -8 }, open: { width: 0.5 } }).always())),
					Prop.one(Tween.animate(Tween.flip({ duration: 200 }))),
				],
				[Dvui.label([Prop.one(Tween.intro(Tween.fade({})))], [Dvui.text("x")])],
			),
		],
	)
