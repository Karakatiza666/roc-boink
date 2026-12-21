app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Asset
import pf.Desktop
import "../../../examples/dvui/widgets_l3/assets/dot.png" as dot_png : List(U8)
import core.View
import core.Ctx

# Batch 2A controls on DVUI's testing backend (tests/dvui/scripts/controls.scm): rich
# text with a span and a link, a radio group, a select picked from its open menu, a slider
# dragged to a value, a progress bar that follows it, icons and an image, focus and hover
# events of widgets, typed shortcuts and `on_key_down`, and the IME composition guard.
Model : { log : Str, color : Str, choice : Str, level : F64, name : Str, saved : I64, keys : I64, hovered : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([dot])
	{ log: "", color: "r", choice: "x", level: 10, name: "", saved: 0, keys: 0, hovered: Bool.False }
}

# An image compiled into the app (an embedded asset; the host never reads a file).
dot : Asset
dot = Asset.from_bytes("dot", dot_png)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Controls"), Dvui.size(640, 480)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(6), Dvui.pad(4)],
				[
					Dvui.label(
						[Dvui.id("rich")],
						[
							Dvui.text("Plain "),
							Dvui.span([Dvui.weight(Bold), Dvui.fg(Rgb(200, 30, 30))], [Dvui.text("bold red")]),
							Dvui.text(" and "),
							Dvui.link("a link", |m| { ..m, log: "link" }),
						],
					),
					Dvui.radio_group(
						[Dvui.id("radio"), Dvui.selected_of(|m| m.color), Dvui.on_pick(|k, m| { ..m, color: k })],
						[Dvui.option("r", "Red"), Dvui.option("g", "Green"), Dvui.option("b", "Blue")],
					),
					Dvui.select(
						[Dvui.id("sel"), Dvui.selected_of(|m| m.choice), Dvui.on_pick(|k, m| { ..m, choice: k })],
						[Dvui.option("x", "Ex"), Dvui.option("y", "Why"), Dvui.option("z", "Zed")],
					),
					Dvui.slider(0, 100, [Dvui.id("level"), Dvui.width(Px(200)), Dvui.step(1), Dvui.number_of(|m| m.level), Dvui.on_slide(|v, m| { ..m, level: v })]),
					Dvui.progress_of(|m| m.level / 100, [Dvui.id("bar"), Dvui.width(Px(200))]),
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.icon(Check, [Dvui.id("ic")]),
							Dvui.icon(AddUser, [Dvui.id("ic2"), Dvui.height(Px(24))]),
							Dvui.image(dot, [Dvui.id("img")]),
						],
					),
					Dvui.text_input([Dvui.id("name"), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v }), Dvui.on_focus(|b, m| { ..m, log: if (b) "focus in" else "focus out" })]),
					Dvui.button([Dvui.id("hb"), Dvui.on_hover(|b, m| { ..m, hovered: b }), Dvui.on_focus(|b, m| { ..m, log: if (b) "hb focus" else "hb blur" })], [Dvui.text("Hover")]),
					Dvui.label([Dvui.id("log")], [Dvui.text_of(|m| m.log)]),
					Dvui.label([Dvui.id("counts")], [Dvui.text_of(|m| "saved ${m.saved.to_str()} keys ${m.keys.to_str()} hovered ${if (m.hovered) "yes" else "no"}")]),
					Dvui.shortcut([Ctrl], S, |m| { ..m, saved: m.saved + 1 }),
					Dvui.shortcut([], F5, |m| { ..m, log: "f5" }),
					Dvui.on_key_down(|e, m| { ..m, keys: m.keys + 1, log: "key ${e.key}" }),
					# An asset the app never added: a check line and a spacer (last: the
					# handles of the rects golden stay).
					Dvui.show(|m| m.name == "missing", Dvui.image(Asset.from_bytes("nowhere", []), [Dvui.id("noimg")])),
				],
			),
		],
	)
