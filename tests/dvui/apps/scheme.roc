app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx

# The app of the DVUI media specs (tests/dvui/scripts/media_*.scm), the DVUI form of
# examples/scheme_l3/app.roc: `#log` lists each turn of `Dvui.on_scheme` and
# `Dvui.on_reduced_motion`; `#hide` removes the two subscriptions; `#renew` replaces them
# with new ones in one update.
Model : { scheme : [Light, Dark], reduce : Bool, log : List(Str), shown : Bool, gen : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { scheme: Light, reduce: Bool.False, log: [], shown: Bool.True, gen: 0 }

subs : U64 -> View(Model)
subs = |_|
	Dvui.column(
		[],
		[
			Dvui.on_scheme(|scheme, m| { ..m, scheme, log: m.log.append(if (scheme == Dark) "scheme dark" else "scheme light") }),
			Dvui.on_reduced_motion(|reduce, m| { ..m, reduce, log: m.log.append(if (reduce) "motion reduce" else "motion no-preference") }),
		],
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Scheme"), Dvui.size(640, 320)],
		[
			Dvui.column(
				[Dvui.gap(4)],
				[
					Dvui.label([Dvui.id("scheme")], [Dvui.text_of(|m| if (m.scheme == Dark) "dark" else "light")]),
					Dvui.label([Dvui.id("motion")], [Dvui.text_of(|m| if (m.reduce) "reduce" else "no-preference")]),
					Dvui.label([Dvui.id("log")], [Dvui.text_of(|m| Str.join_with(m.log, ", "))]),
					Dvui.button([Dvui.id("hide"), Dvui.on_click(|m| { ..m, shown: !m.shown })], [Dvui.text_of(|m| if (m.shown) "hide" else "show")]),
					Dvui.button([Dvui.id("renew"), Dvui.on_click(|m| { ..m, gen: m.gen + 1 })], [Dvui.text("renew")]),
					Dvui.show(|m| m.shown, View.switch_on(|m| m.gen % 2, [0, 1], subs)),
				],
			),
		],
	)
