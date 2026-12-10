app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

# The positive case: a helper prop for any clickable widget through the
# `Dvui.Clickable` where alias, a shared `Style`, `Prop.all`, hex colors and
# the write hints all type-check.
import core.App
import dvui.Dvui
import dvui.Prop
import dvui.Style
import core.View
import core.Ctx

Model : { log : List(Str), draft : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: [], draft: "" }

log_click : Str -> Prop(Model, w) where [w.Dvui.Clickable]
log_click = |what| Dvui.on_click(|m| { ..m, log: m.log.append(what) })

card : Style
card = Style.new.pad(8).radius(6).bg(0xf0f0f0)

view : View(Model)
view =
	Dvui.window(
		[],
		[
			Dvui.column(
				[Dvui.style(card), log_click("column"), Prop.all([Dvui.gap(4), Dvui.align(Center)])],
				[
					Dvui.button([Dvui.style(card), log_click("button")], [Dvui.text("b")]),
					Dvui.text_input([Dvui.value_of(|m| m.draft), Dvui.on_input(|v, m| { ..m, draft: v }).writes("draft")]),
				],
			),
		],
	)
