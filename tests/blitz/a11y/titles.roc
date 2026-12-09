app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, on_click, text]
import core.View
import core.Ctx
import pf.Window

# AX1: the window nodes' names (check.py check_titles). The main window has no title; the
# second one's title is the model's, and its content never changes, so only the title does.
Model : { renames : U64, clear : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { renames: 0, clear: Bool.False }

title : Model -> Str
title = |m| if (m.clear) "" else "Second ${m.renames.to_str()}"

view : View(Model)
view =
	el(
		"div",
		[],
		[
			Window.window(
				[Window.size(300, 200)],
				el(
					"div",
					[],
					[
						el("button", [attr("id", "rename"), on_click(|m| { renames: m.renames + 1, clear: Bool.False })], [text("Rename")]),
						el("button", [attr("id", "clear"), on_click(|m| { ..m, clear: Bool.True })], [text("Clear")]),
					],
				),
			),
			Window.window([Window.title_of(title), Window.size(240, 120)], el("p", [], [text("The second window")])),
			Window.window([Window.title("Third"), Window.size(240, 120)], el("p", [], [text("The third window")])),
		],
	)
