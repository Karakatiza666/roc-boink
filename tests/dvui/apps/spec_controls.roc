app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui exposing [button, checkbox, column, label, on_click, select, text, text_input, text_of, window]
import core.View
import core.Ctx

# The test app of the DVUI spec driver (docs/BOINK_SPECS.md 6.2, tests/dvui/specs/spec_controls.scm):
# a text input named by `a11y`, a checkbox, a select and a button, each with a label that
# shows what it wrote.
Model : { name : Str, agree : Bool, size : Str, sent : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", agree: Bool.False, size: "s", sent: "" }

view : View(Model)
view =
	window(
		[Dvui.title("Controls")],
		[
			column(
				[],
				[
					text_input([Dvui.id("name"), Dvui.a11y("Name"), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v })]),
					label([Dvui.id("greeting")], [text_of(|m| "Hello ${m.name}")]),
					checkbox([Dvui.id("agree"), Dvui.checked_of(|m| m.agree), Dvui.on_toggle(|b, m| { ..m, agree: b })], [text("I agree")]),
					label([Dvui.id("agreed")], [text_of(|m| if (m.agree) "agreed true" else "agreed false")]),
					select([Dvui.id("size"), Dvui.selected_of(|m| m.size), Dvui.on_pick(|k, m| { ..m, size: k })], [Dvui.option("s", "Small"), Dvui.option("l", "Large")]),
					label([Dvui.id("size-shown")], [text_of(|m| "size ${m.size}")]),
					button([Dvui.id("send"), on_click(|m| { ..m, sent: m.name })], [text("Send")]),
					label([Dvui.id("sent")], [text_of(|m| "sent ${m.sent}")]),
				],
			),
			# `<boink:title>` of a template: the window's title is the last mounted one (RT10).
			View.title(|m| "Controls: ${m.name}"),
		],
	)
