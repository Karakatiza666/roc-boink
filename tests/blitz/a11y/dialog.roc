app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, el, on, on_click_with, text]
import core.View
import core.Ctx

# DF6: a modal dialog over AT-SPI (check.py check_dialog). `Delete` shows the dialog with
# `show_modal!`; while it is open, the page is inert (`Delete` is not focusable). `Yes` closes
# it with `close_modal!`.
Model : { open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { open: Bool.False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"button",
				[
					on_click_with(
						|_, ctx| {
							ctx.show_modal!("#confirm")
							{ open: Bool.True }
						},
					),
				],
				[text("Delete")],
			),
			el(
				"dialog",
				[attr("id", "confirm"), attr("aria-label", "Really delete?"), bool_of("open", |m| m.open), on("close", |_, _| { open: Bool.False })],
				[
					el(
						"button",
						[
							on_click_with(
								|_, ctx| {
									ctx.close_modal!("#confirm")
									{ open: Bool.False }
								},
							),
						],
						[text("Yes")],
					),
				],
			),
		],
	)
