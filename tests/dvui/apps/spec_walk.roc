app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx

# The test app of the DVUI walk's spec steps (docs/BOINK_SPECS.md 6.4,
# tests/dvui/specs/walk.scm): a text input that echoes what is typed and sends it on
# Enter, a button with focus and hover events, a slider, the keys no widget takes
# (`on_key_down`) and the system color scheme (`on_scheme`), each shown in a label.
Model : { name : Str, sent : Str, log : Str, keys : I64, hovered : Bool, level : F64, scheme : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { name: "", sent: "", log: "", keys: 0, hovered: Bool.False, level: 10, scheme: "" }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Walk"), Dvui.size(480, 360)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(6), Dvui.pad(4)],
				[
					Dvui.text_input(
						[
							Dvui.id("name"),
							Dvui.a11y("Name"),
							Dvui.value_of(|m| m.name),
							Dvui.on_input(|v, m| { ..m, name: v }),
							Dvui.on_submit(|_v, m| { ..m, sent: m.name }),
							Dvui.on_focus(|b, m| { ..m, log: if (b) "focus in" else "focus out" }),
						],
					),
					Dvui.label([Dvui.id("echo")], [Dvui.text_of(|m| "name ${m.name}")]),
					Dvui.label([Dvui.id("sent")], [Dvui.text_of(|m| "sent ${m.sent}")]),
					Dvui.button([Dvui.id("hb"), Dvui.on_hover(|b, m| { ..m, hovered: b }), Dvui.on_focus(|b, m| { ..m, log: if (b) "hb focus" else "hb blur" })], [Dvui.text("Hover")]),
					Dvui.slider(0, 100, [Dvui.id("level"), Dvui.width(Px(200)), Dvui.step(1), Dvui.number_of(|m| m.level), Dvui.on_slide(|v, m| { ..m, level: v })]),
					Dvui.label([Dvui.id("log")], [Dvui.text_of(|m| m.log)]),
					Dvui.label([Dvui.id("hovered")], [Dvui.text_of(|m| if (m.hovered) "hovered yes" else "hovered no")]),
					Dvui.label([Dvui.id("scheme")], [Dvui.text_of(|m| "scheme ${m.scheme}")]),
					Dvui.on_key_down(|e, m| { ..m, keys: m.keys + 1, log: "key ${e.key}" }),
					Dvui.scope("/scheme", Dvui.on_scheme(|s, m| { ..m, scheme: if (s == Dark) "dark" else "light" })),
				],
			),
		],
	)
