app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Tween
import core.View
import core.Ctx

# K6 (tests/dvui/scripts/play.scm): the DVUI host plays `play:` (`Dvui.play`). A forever
# loop from the first mount, a loop beside an intro and an outro, three passes after a delay,
# a loop under reduced motion with `always`, and a spec of 0 ms (a check line).
Model : { both : Bool, finite : Bool, calm : Bool, zero : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { both: Bool.False, finite: Bool.False, calm: Bool.False, zero: Bool.False }

view : View(Model)
view =
	Dvui.window(
		[],
		[
			Dvui.column(
				[Dvui.id("main")],
				[
					Dvui.row(
						[],
						[
							button("both_btn", |m| { ..m, both: !m.both }),
							button("finite_btn", |m| { ..m, finite: !m.finite }),
							button("calm_btn", |m| { ..m, calm: !m.calm }),
							button("zero_btn", |m| { ..m, zero: !m.zero }),
						],
					),
					Dvui.label([Dvui.id("first"), Dvui.play(Tween.fade({ duration: 200 }).forever().alternate())], [Dvui.text("first")]),
					# A loop of the offset beside an intro and an outro of the alpha.
					Dvui.show(
						|m| m.both,
						Dvui.label(
							[Dvui.id("both"), Dvui.play(Tween.between({ duration: 400, closed: { dx: 8 }, open: {} }).forever()), Dvui.in_out(Tween.fade({ duration: 200 }))],
							[Dvui.text("both")],
						),
					),
					Dvui.show(|m| m.finite, Dvui.label([Dvui.id("finite"), Dvui.play(Tween.fade({ duration: 200, delay: 100 }).repeat(3))], [Dvui.text("finite")])),
					Dvui.show(|m| m.calm, Dvui.label([Dvui.id("calm"), Dvui.play(Tween.fade({ duration: 200 }).forever().always())], [Dvui.text("calm")])),
					Dvui.show(|m| m.zero, Dvui.label([Dvui.id("zero"), Dvui.play(Tween.fade({ duration: 0 }).forever())], [Dvui.text("zero")])),
				],
			),
		],
	)

button : Str, (Model -> Model) -> View(Model)
button = |name, f| Dvui.button([Dvui.id(name), Dvui.on_click(f)], [Dvui.text(name)])
