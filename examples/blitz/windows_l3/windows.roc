app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of]
import core.View
import core.Ctx
import pf.Window

# Milestone M6: several windows (the intents of tests/dvui/window/windows.txt). A main
# window with a live title; a preferences window that opens from a button, takes typing,
# has its own Ctrl+S, closes through its on_close or its Done button; a bare window with
# no on_close (the window manager's close leaves it open); focus moves into another
# window (`Ctx.focus!`) and raises a window (`Window.focus!`); Quit unmounts the main
# window, which ends the app. The arguments `prefs` and `bare` open those windows at the
# start (the window smoke check: three OS windows).
Model : {
	prefs : Bool,
	bare : Bool,
	main_open : Bool,
	name : Str,
	main_saves : U64,
	child_saves : U64,
	prefs_closes : U64,
	closes : U64,
	raised : Str,
	wide : Bool,
}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, _ctx| { prefs: args.contains("prefs"), bare: args.contains("bare"), main_open: Bool.True, name: "", main_saves: 0, child_saves: 0, prefs_closes: 0, closes: 0, raised: "", wide: Bool.False }

css : Str
css = "body { margin: 0; font-size: 14px; } button, input { display: block; margin: 4px; font-size: 14px; }"

main_view : View(Model)
main_view =
	el(
		"div",
		[attr("id", "main")],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "open_prefs"), Html.on_click(|m| { ..m, prefs: Bool.True })], [text("Preferences")]),
			el("button", [attr("id", "toggle_bare"), Html.on_click(|m| { ..m, bare: !m.bare })], [text("Bare window")]),
			el(
				"button",
				[
					attr("id", "edit_name"),
					Html.on_click_with(
						|m, ctx| {
							Ctx.focus!(ctx, "#prefs_name")
							m
						},
					),
				],
				[text("Edit name")],
			),
			el(
				"button",
				[
					attr("id", "raise"),
					Html.on_click_with(
						|m, _ctx| {
							ok = Window.focus!("#prefs")
							{ ..m, raised: if (ok) "yes" else "no" }
						},
					),
				],
				[text("Raise")],
			),
			el("button", [attr("id", "quit"), Html.on_click(|m| { ..m, main_open: Bool.False })], [text("Quit")]),
			el("p", [attr("id", "echo")], [text_of(|m| m.name)]),
			el("p", [attr("id", "closes")], [text_of(|m| "closes: ${m.closes.to_str()}")]),
			el("p", [attr("id", "raised")], [text_of(|m| "raised: ${m.raised}")]),
			Html.keyboard("keydown", ["s"], Bool.True, |k, m| if (k.mods == { ..Html.no_mods, primary: Bool.True }) { ..m, main_saves: m.main_saves + 1 } else m),
		],
	)

prefs_view : View(Model)
prefs_view =
	el(
		"div",
		[attr("id", "prefs_body")],
		[
			el("style", [], [text(css)]),
			el("input", [attr("id", "prefs_name"), Html.prop_of("value", |m| m.name), Html.on("input", |v, m| { ..m, name: v })], []),
			el("button", [attr("id", "prefs_wide"), Html.on_click(|m| { ..m, wide: !m.wide })], [text("Wider")]),
			el("button", [attr("id", "prefs_done"), Html.on_click(|m| { ..m, prefs: Bool.False })], [text("Done")]),
			Html.keyboard("keydown", ["s"], Bool.True, |k, m| if (k.mods == { ..Html.no_mods, primary: Bool.True }) { ..m, child_saves: m.child_saves + 1 } else m),
		],
	)

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Html.show(
				|m| m.main_open,
				Window.window(
					[
						attr("id", "main_window"),
						Window.title_of(|m| if (m.prefs) "Windows (prefs open)" else "Windows"),
						Window.size(420, 320),
						Window.on_close(|m| { ..m, closes: m.closes + 1 }),
					],
					main_view,
				),
			),
			Html.show(
				|m| m.prefs,
				Window.window(
					[
						attr("id", "prefs"),
						Window.title("Preferences"),
						Html.attr_of("size", |m| if (m.wide) "400x200" else "300x200"),
						Window.on_close(|m| { ..m, prefs: Bool.False, prefs_closes: m.prefs_closes + 1 }),
					]
						.concat(Window.min_size(200, 150))
						.concat(Window.max_size(800, 600)),
					prefs_view,
				),
			),
			Html.show(
				|m| m.bare,
				Window.window([attr("id", "bare"), Window.title("Bare"), Window.size(240, 120), Window.resizable(Bool.False)], el("p", [attr("id", "bare_text")], [text("No on_close: closing does nothing")])),
			),
		],
	)
