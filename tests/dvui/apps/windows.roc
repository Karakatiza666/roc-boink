app [Model, main] {
	core: "../../../packages/core/main.roc",
	dvui: "../../../packages/dvui/main.roc",
	pf: platform "../../../platforms/dvui/main.roc",
}

import core.App
import dvui.Dvui
import dvui.Theme
import dvui.Asset
import pf.Desktop
# DVUI's Hack fonts (MIT), compiled into the app. They are in the DVUI package that
# `zig build -Ddvui` fetches into zig-pkg/ (the only builds of this test app).
import "../../../zig-pkg/dvui-0.6.0-dev-AQFJmZgmBAGqbzc6FF8Y97w_IncZTfl3Z1mp13NdLWnb/src/fonts/hack/Hack-Regular.ttf" as hack_regular : List(U8)
import "../../../zig-pkg/dvui-0.6.0-dev-AQFJmZgmBAGqbzc6FF8Y97w_IncZTfl3Z1mp13NdLWnb/src/fonts/hack/Hack-Bold.ttf" as hack_bold : List(U8)
import "../../../zig-pkg/dvui-0.6.0-dev-AQFJmZgmBAGqbzc6FF8Y97w_IncZTfl3Z1mp13NdLWnb/src/fonts/hack/Hack-Italic.ttf" as hack_italic : List(U8)
import core.View
import core.Ctx

# Windows, themes and fonts (phase 16, batch 2B; docs/gpu/DESIGN.md 6.13). The main
# window follows the system's light/dark setting (`theme_auto`) and keeps itself open on
# the first close (`on_close`: the model decides; "Quit" unmounts every window, which
# ends the app). "Preferences" mounts a child window (nested in the main tree: the host
# hoists it into its own OS window) with its own dark theme and an `on_close` that
# unmounts it. The fonts block: real bold and italic faces from files
# (`font_face_variant`), the theme's monospace and serif families, `text_align`.
# Headless (tests/dvui/scripts/windows.scm, DVUI's testing backend: no OS windows,
# the child is walked in place) and in a real window (tests/dvui/window/windows.txt).
# The fonts are embedded assets (DVUI's Hack, compiled into the app).
# Batch 3B: Ctrl+S inside the child window is the child's shortcut (key subscriptions of
# a child OS window get that window's keys); Ctrl+B in the main window mounts a bare child
# window without `on_close`: a user close leaves it open (a check line says so).
Model : { running : Bool, prefs : Bool, closes : U64, prefs_closes : U64, name : Str, bare : Bool, child_saves : U64, main_saves : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {
	Desktop.add_assets!([hack, hack_b, hack_i])
	{ running: Bool.True, prefs: Bool.False, closes: 0, prefs_closes: 0, name: "", bare: Bool.False, child_saves: 0, main_saves: 0 }
}

hack : Asset
hack = Asset.from_bytes("hack", hack_regular)

hack_b : Asset
hack_b = Asset.from_bytes("hack-bold", hack_bold)

hack_i : Asset
hack_i = Asset.from_bytes("hack-italic", hack_italic)

view : View(Model)
view =
	Dvui.show(
		|m| m.running,
		Dvui.window(
			[
				Dvui.id("main"),
				Dvui.title_of(|m| if (m.prefs) "Windows (prefs open)" else "Windows"),
				Dvui.size(480, 360),
				Dvui.theme_auto(Theme.light, Theme.dark),
				Dvui.font_face("Hack", hack),
				Dvui.font_face_variant("Hack", Bold, hack_b),
				Dvui.font_face_variant("Hack", Italic, hack_i),
				Dvui.on_close(|m| { ..m, closes: m.closes + 1 }),
			],
			[
				Dvui.column(
					[Dvui.id("page"), Dvui.width(Fill), Dvui.height(Fill), Dvui.pad(8), Dvui.gap(6)],
					[
						Dvui.row(
							[Dvui.gap(8), Dvui.align(Center)],
							[
								Dvui.button([Dvui.id("open_prefs"), Dvui.on_click(|m| { ..m, prefs: !m.prefs })], [Dvui.text("Preferences")]),
								Dvui.label([Dvui.id("closes")], [Dvui.text_of(|m| "closes: ${m.closes.to_str()}")]),
								Dvui.label([Dvui.id("echo"), Dvui.fg(Token(TextMuted))], [Dvui.text_of(|m| m.name)]),
							],
						),
						Dvui.label([Dvui.id("al_left"), Dvui.width(Px(300)), Dvui.bg(Token(SurfaceSubtle)), Dvui.text_align(Left)], [Dvui.text("left")]),
						Dvui.label([Dvui.id("al_center"), Dvui.width(Px(300)), Dvui.bg(Token(SurfaceSubtle)), Dvui.text_align(Center)], [Dvui.text("center")]),
						Dvui.label([Dvui.id("al_right"), Dvui.width(Px(300)), Dvui.bg(Token(SurfaceSubtle)), Dvui.text_align(Right)], [Dvui.text("right")]),
						Dvui.label([Dvui.id("mono"), Dvui.font_family(Mono)], [Dvui.text("mono 0123456789 iiii WWWW")]),
						Dvui.label([Dvui.id("serif"), Dvui.font_family(Serif)], [Dvui.text("serif Hamburgefonstiv")]),
						Dvui.row(
							[Dvui.gap(8)],
							[
								Dvui.label([Dvui.id("hack"), Dvui.font("Hack")], [Dvui.text("Hack")]),
								Dvui.label([Dvui.id("hack_bold"), Dvui.font("Hack"), Dvui.weight(Bold)], [Dvui.text("Hack bold")]),
								Dvui.label([Dvui.id("hack_italic"), Dvui.font("Hack"), Dvui.italic({})], [Dvui.text("Hack italic")]),
							],
						),
						Dvui.row(
							[Dvui.gap(8)],
							[
								Dvui.label([Dvui.id("hover_role"), Dvui.pad(4), Dvui.bg(Token(PrimaryHover)), Dvui.fg(Token(PrimaryText))], [Dvui.text("primary hover")]),
								Dvui.label([Dvui.id("press_role"), Dvui.pad(4), Dvui.bg(Token(DangerPress)), Dvui.fg(Token(DangerText)), Dvui.cursor(NotAllowed)], [Dvui.text("danger press")]),
								Dvui.button([Dvui.id("quit"), Dvui.on_click(|m| { ..m, running: Bool.False })], [Dvui.text("Quit")]),
							],
						),
						Dvui.show(|m| m.prefs, prefs_window),
						Dvui.show(|m| m.bare, bare_window),
						Dvui.shortcut([Ctrl], B, |m| { ..m, bare: !m.bare }),
						Dvui.shortcut([Ctrl], S, |m| { ..m, main_saves: m.main_saves + 1 }),
					],
				),
			],
		),
	)

prefs_window : View(Model)
prefs_window =
	Dvui.window(
		[
			Dvui.id("prefs"),
			Dvui.title("Preferences"),
			Dvui.size(320, 200),
			Dvui.theme(Theme.dark),
			Dvui.on_close(|m| { ..m, prefs: Bool.False, prefs_closes: m.prefs_closes + 1 }),
		],
		[
			Dvui.column(
				[Dvui.width(Fill), Dvui.height(Fill), Dvui.pad(10), Dvui.gap(6)],
				[
					Dvui.label([Dvui.id("prefs_title"), Dvui.weight(Bold)], [Dvui.text("Preferences")]),
					Dvui.text_input([Dvui.id("prefs_name"), Dvui.width(Fill), Dvui.placeholder("Your name"), Dvui.value_of(|m| m.name), Dvui.on_input(|v, m| { ..m, name: v })]),
					Dvui.button([Dvui.id("prefs_done"), Dvui.on_click(|m| { ..m, prefs: Bool.False })], [Dvui.text("Done")]),
					Dvui.shortcut([Ctrl], S, |m| { ..m, child_saves: m.child_saves + 1 }),
				],
			),
		],
	)

bare_window : View(Model)
bare_window =
	Dvui.window(
		[Dvui.id("bare"), Dvui.title("Bare"), Dvui.size(240, 120)],
		[Dvui.label([Dvui.id("bare_text"), Dvui.pad(10)], [Dvui.text("No on_close: closing does nothing")])],
	)
