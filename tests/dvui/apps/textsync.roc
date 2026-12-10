app [Model, main] {
	pf: platform "../../../platforms/dvui/main.roc",
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx

# The round-2 prototype's tree as an app (docs/gpu/round2-ui.md 10), driven through
# DVUI's testing backend by tests/dvui/scripts/textsync.scm (phase 8): a model that
# upper-cases what is typed (the caret must stay where the user types), Enter clears,
# a checkbox owned by the model, a button inside a clickable row (innermost wins).
Model : { count : I64, name : Str, submitted : Str, agree : Bool, rows : I64, inners : I64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { count: 0, name: "", submitted: "", agree: Bool.False, rows: 0, inners: 0 }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Text sync"), Dvui.size(420, 440)],
		[
			Dvui.column(
				[Dvui.id("root"), Dvui.pad(12), Dvui.gap(8), Dvui.width(Fill), Dvui.height(Fill)],
				[
					Dvui.label([Dvui.id("title"), Dvui.weight(Bold), Dvui.font_size(16)], [Dvui.text("Boink on DVUI")]),
					Dvui.row(
						[Dvui.id("bar"), Dvui.gap(8), Dvui.align(Center)],
						[
							Dvui.button([Dvui.id("inc"), Dvui.on_click(|m| { ..m, count: m.count + 1 })], [Dvui.text("+1")]),
							Dvui.label([Dvui.id("count")], [Dvui.text_of(|m| "count ${m.count.to_str()}")]),
						],
					),
					Dvui.text_input(
						[
							Dvui.id("name"),
							Dvui.width(Fill),
							Dvui.value_of(|m| m.name),
							Dvui.on_input(|v, m| { ..m, name: v.with_ascii_uppercased() }),
							Dvui.on_submit(|_, m| { ..m, submitted: m.name, name: "" }),
						],
					),
					Dvui.label([Dvui.id("greet")], [Dvui.text_of(|m| "hello ${m.name}")]),
					Dvui.label([Dvui.id("submitted")], [Dvui.text_of(|m| m.submitted)]),
					Dvui.checkbox([Dvui.id("agree"), Dvui.checked_of(|m| m.agree), Dvui.on_toggle(|b, m| { ..m, agree: b })], [Dvui.text("I agree")]),
					Dvui.row(
						[
							Dvui.id("card"),
							Dvui.pad(8),
							Dvui.gap(8),
							Dvui.radius(6),
							Dvui.align(Center),
							Dvui.bg(Rgb(232, 232, 240)),
							Dvui.hover(Dvui.bg(Rgb(200, 216, 255))),
							Dvui.on_click(|m| { ..m, rows: m.rows + 1 }),
						],
						[
							Dvui.label([], [Dvui.text("clickable row")]),
							Dvui.button([Dvui.id("inner"), Dvui.on_click(|m| { ..m, inners: m.inners + 1 })], [Dvui.text("inner")]),
						],
					),
					Dvui.label([Dvui.id("clicks")], [Dvui.text_of(|m| "row ${m.rows.to_str()} inner ${m.inners.to_str()}")]),
					Dvui.button([Dvui.id("off"), Dvui.disabled_of(|_| Bool.True), Dvui.on_click(|m| { ..m, count: m.count + 100 })], [Dvui.text("never")]),
				],
			),
		],
	)
