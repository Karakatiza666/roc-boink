app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import core.View
import core.Ctx

# Batch 2A overlays and panes on DVUI's testing backend (tests/dvui/scripts/overlays.scm):
# a menu bar with a submenu and an accelerator hint, a modal dialog (a button, Escape, the
# gray area), a model-owned popover and a hover popover, a context menu, tabs (the content
# is a `switch`), a split pane with a model-owned ratio, and two expanders (model-owned and
# host-owned).
Model : { confirm : Bool, pop : Bool, log : Str, tab : Str, ratio : F64, more : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { confirm: Bool.False, pop: Bool.False, log: "", tab: "a", ratio: 0.5, more: Bool.False }

say : Str -> (Model -> Model)
say = |t| |m| { ..m, log: t }

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Overlays"), Dvui.size(640, 480)],
		[
			Dvui.column(
				[Dvui.id("page"), Dvui.gap(6), Dvui.width(Fill)],
				[
					Dvui.menu_bar(
						[
							Dvui.menu(
								"File",
								[
									Dvui.menu_item([Dvui.id("open"), Dvui.on_click(say("open"))], [Dvui.text("Open")]),
									Dvui.menu("Recent", [Dvui.menu_item([Dvui.id("recent1"), Dvui.on_click(say("recent"))], [Dvui.text("a.txt")])]),
									Dvui.separator({}),
									Dvui.menu_item([Dvui.id("quit"), Dvui.accel("Ctrl+Q"), Dvui.on_click(say("quit"))], [Dvui.text("Quit")]),
								],
							),
							Dvui.menu_item([Dvui.id("help"), Dvui.on_click(say("help"))], [Dvui.text("Help")]),
						],
					),
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.button([Dvui.id("ask"), Dvui.on_click(|m| { ..m, confirm: Bool.True })], [Dvui.text("Delete...")]),
							Dvui.label([Dvui.id("log")], [Dvui.text_of(|m| m.log)]),
						],
					),
					Dvui.show(
						|m| m.confirm,
						Dvui.dialog(
							[Dvui.id("dlg"), Dvui.pad(16), Dvui.gap(8), Dvui.on_dismiss(|m| { ..m, confirm: Bool.False, log: "dismissed" })],
							[
								Dvui.label([], [Dvui.text("Delete the file?")]),
								Dvui.button([Dvui.id("yes"), Dvui.on_click(|m| { ..m, confirm: Bool.False, log: "yes" })], [Dvui.text("Delete")]),
							],
						),
					),
					Dvui.tabs(
						[Dvui.id("tabs"), Dvui.width(Px(400))],
						|m| m.tab,
						|k, m| { ..m, tab: k },
						[
							{ key: "a", title: "Alpha", content: Dvui.label([Dvui.id("ta")], [Dvui.text("A content")]) },
							{ key: "b", title: "Beta", content: Dvui.label([Dvui.id("tb")], [Dvui.text("B content")]) },
						],
					),
					Dvui.split(
						Horizontal,
						[Dvui.id("split"), Dvui.width(Px(400)), Dvui.height(Px(40)), Dvui.ratio_of(|m| m.ratio), Dvui.on_split(|r, m| { ..m, ratio: r })],
						Dvui.label([Dvui.id("left")], [Dvui.text("Left")]),
						Dvui.label([Dvui.id("right")], [Dvui.text("Right")]),
					),
					Dvui.expander("More", [Dvui.id("more"), Dvui.open_of(|m| m.more), Dvui.on_open(|b, m| { ..m, more: b })], [Dvui.label([Dvui.id("morebody")], [Dvui.text("Hidden stuff")])]),
					Dvui.expander("Host", [Dvui.id("host")], [Dvui.label([Dvui.id("hostbody")], [Dvui.text("Host-owned")])]),
					Dvui.row(
						[Dvui.gap(8)],
						[
							Dvui.popover(
								[Dvui.id("pop"), Dvui.open_of(|m| m.pop), Dvui.on_dismiss(|m| { ..m, pop: Bool.False }), Dvui.placement(Below), Dvui.pad(8)],
								Dvui.button([Dvui.id("toggle"), Dvui.on_click(|m| { ..m, pop: !m.pop })], [Dvui.text("Options")]),
								[
									Dvui.label([Dvui.id("popbody")], [Dvui.text("Popover body")]),
									Dvui.button([Dvui.id("inpop"), Dvui.on_click(say("inpop"))], [Dvui.text("Inside")]),
								],
							),
							Dvui.popover(
								[Dvui.id("hov"), Dvui.on_open(|b, m| { ..m, log: if b "hover open" else "hover closed" })],
								Dvui.label([Dvui.id("hovanchor"), Dvui.pad(4)], [Dvui.text("hover me")]),
								[Dvui.label([Dvui.id("hovbody")], [Dvui.text("Tip body")])],
							),
							Dvui.context_menu(
								[Dvui.menu_item([Dvui.id("ctxcopy"), Dvui.on_click(say("copy"))], [Dvui.text("Copy")])],
								Dvui.label([Dvui.id("ctxtarget"), Dvui.pad(4)], [Dvui.text("Right-click here")]),
							),
						],
					),
				],
			),
		],
	)
