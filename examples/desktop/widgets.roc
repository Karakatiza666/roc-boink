app [Model, init!, view] {
	pf: platform "../../platforms/desktop/main.roc",
	core: "../../packages/core/main.roc",
	dvui: "../../packages/dvui/main.roc",
}

import dvui.Dvui
import core.View
import core.Ctx

# The batch 2A widgets in one window: a menu bar (a submenu, accelerator hints), typed
# shortcuts, tabs, a split pane with a model-owned ratio, rich text with a link, a radio
# group, a progress bar driven by a slider, icons and an image, expanders, a popover, a
# hover popover, a context menu and a modal dialog. Run it from the repository root (the
# image path is relative): zig build desktop-run -Ddesktop -Dapp=examples/desktop/widgets.roc
Model : { tab : Str, ratio : F64, level : F64, color : Str, confirm : Bool, pop : Bool, status : Str, saved : U64 }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { tab: "home", ratio: 0.35, level: 40, color: "g", confirm: Bool.False, pop: Bool.False, status: "Ready", saved: 0 }

say : Str -> (Model -> Model)
say = |t| |m| { ..m, status: t }

save : Model -> Model
save = |m| { ..m, saved: m.saved + 1, status: "Saved (${(m.saved + 1).to_str()})" }

menus : View(Model)
menus =
	Dvui.menu_bar(
		[
			Dvui.menu(
				"File",
				[
					Dvui.menu_item([Dvui.accel("Ctrl+S"), Dvui.on_click(save)], [Dvui.text("Save")]),
					Dvui.menu("Recent", [Dvui.menu_item([Dvui.on_click(say("Opened notes.txt"))], [Dvui.text("notes.txt")]), Dvui.menu_item([Dvui.on_click(say("Opened plan.md"))], [Dvui.text("plan.md")])]),
					Dvui.separator({}),
					Dvui.menu_item([Dvui.accel("Ctrl+D"), Dvui.on_click(|m| { ..m, confirm: Bool.True })], [Dvui.text("Delete...")]),
				],
			),
			Dvui.menu("Help", [Dvui.menu_item([Dvui.accel("F1"), Dvui.on_click(say("No help yet"))], [Dvui.text("Contents")])]),
		],
	)

home : View(Model)
home =
	Dvui.column(
		[Dvui.gap(10), Dvui.pad(8)],
		[
			Dvui.label(
				[],
				[
					Dvui.text("Widgets with "),
					Dvui.span([Dvui.weight(Bold)], [Dvui.text("typed props")]),
					Dvui.text(", "),
					Dvui.span([Dvui.fg(Rgb(200, 60, 30))], [Dvui.text("spans")]),
					Dvui.text(" and "),
					Dvui.link("a link", say("Link clicked")),
					Dvui.text("."),
				],
			),
			Dvui.radio_group(
				[Dvui.selected_of(|m| m.color), Dvui.on_pick(|k, m| { ..m, color: k, status: "Color ${k}" })],
				[Dvui.option("r", "Red"), Dvui.option("g", "Green"), Dvui.option("b", "Blue")],
			),
			Dvui.row(
				[Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.slider(0, 100, [Dvui.width(Px(180)), Dvui.step(1), Dvui.number_of(|m| m.level), Dvui.on_slide(|v, m| { ..m, level: v })]),
					Dvui.text_of(|m| "${m.level.to_str()}%"),
				],
			),
			Dvui.progress_of(|m| m.level / 100, [Dvui.width(Px(240))]),
			Dvui.row(
				[Dvui.gap(10), Dvui.align(Center)],
				[
					Dvui.icon("check", [Dvui.height(Px(20))]),
					Dvui.icon("add-user", [Dvui.height(Px(20))]),
					Dvui.icon("cog", [Dvui.height(Px(20))]),
					Dvui.image("examples/desktop/assets/dot.png", []),
				],
			),
			Dvui.expander("Details", [], [Dvui.label([], [Dvui.text("An expander keeps its open state in the host unless open_of is given.")])]),
			Dvui.row(
				[Dvui.gap(8), Dvui.align(Center)],
				[
					Dvui.popover(
						[Dvui.open_of(|m| m.pop), Dvui.on_dismiss(|m| { ..m, pop: Bool.False }), Dvui.placement(Below), Dvui.pad(10), Dvui.gap(6)],
						Dvui.button([Dvui.on_click(|m| { ..m, pop: !m.pop })], [Dvui.text("Options")]),
						[Dvui.label([], [Dvui.text("A popover")]), Dvui.button([Dvui.on_click(|m| { ..m, pop: Bool.False, status: "Applied" })], [Dvui.text("Apply")])],
					),
					Dvui.popover([], Dvui.label([Dvui.pad(4)], [Dvui.text("Hover me")]), [Dvui.label([Dvui.pad(4)], [Dvui.text("A hover popover")])]),
					Dvui.context_menu(
						[Dvui.menu_item([Dvui.on_click(say("Copied"))], [Dvui.text("Copy")]), Dvui.menu_item([Dvui.on_click(say("Pasted"))], [Dvui.text("Paste")])],
						Dvui.label([Dvui.pad(4)], [Dvui.text("Right-click me")]),
					),
				],
			),
		],
	)

panes : View(Model)
panes =
	Dvui.split(
		Horizontal,
		[Dvui.width(Fill), Dvui.height(Px(260)), Dvui.ratio_of(|m| m.ratio), Dvui.on_split(|r, m| { ..m, ratio: r })],
		Dvui.column([Dvui.pad(8)], [Dvui.label([], [Dvui.text("Left pane")]), Dvui.text_of(|m| "ratio ${m.ratio.to_str()}")]),
		Dvui.column([Dvui.pad(8)], [Dvui.label([], [Dvui.text("Right pane")])]),
	)

view : View(Model)
view =
	Dvui.window(
		[Dvui.title("Widgets"), Dvui.size(560, 520)],
		[
			Dvui.column(
				[Dvui.gap(6), Dvui.width(Fill)],
				[
					menus,
					Dvui.tabs(
						[Dvui.width(Fill)],
						|m| m.tab,
						|k, m| { ..m, tab: k },
						[{ key: "home", title: "Home", content: home }, { key: "panes", title: "Panes", content: panes }],
					),
					Dvui.label([Dvui.pad(4)], [Dvui.text_of(|m| m.status)]),
					Dvui.show(
						|m| m.confirm,
						Dvui.dialog(
							[Dvui.pad(16), Dvui.gap(10), Dvui.on_dismiss(|m| { ..m, confirm: Bool.False, status: "Kept" })],
							[
								Dvui.label([], [Dvui.text("Delete the file?")]),
								Dvui.row(
									[Dvui.gap(8)],
									[
										Dvui.button([Dvui.on_click(|m| { ..m, confirm: Bool.False, status: "Deleted" })], [Dvui.text("Delete")]),
										Dvui.button([Dvui.on_click(|m| { ..m, confirm: Bool.False, status: "Kept" })], [Dvui.text("Cancel")]),
									],
								),
							],
						),
					),
					Dvui.shortcut([Ctrl], S, save),
					Dvui.shortcut([Ctrl], D, |m| { ..m, confirm: Bool.True }),
					Dvui.shortcut([], F1, say("No help yet")),
				],
			),
		],
	)
