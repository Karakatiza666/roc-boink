app [Model, main] {
	pf: platform "../../platforms/web/main.roc",
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, el, on, on_click_with, text, text_of]
import core.View
import core.Ctx

# The Joy modal example (niclas-ahden/joy) on the block host.
# `show_modal!` and `close_modal!` drive the `<dialog>`. The model also keeps
# the `open` state, so the static render has the same `open` attribute as the
# live DOM (the render law). The browser can close the dialog itself: Escape, or
# a button of a `<form method="dialog">`. The `close` event tells the model.
Model : { opened : U64, confirmed : U64, closed : U64, open : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { opened: 0, confirmed: 0, closed: 0, open: False }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el(
				"button",
				[
					attr("id", "open"),
					on_click_with(
						|m, ctx| {
							ctx.show_modal!("#confirm")
							{ ..m, opened: m.opened + 1, open: True }
						},
					),
				],
				[text("Delete everything")],
			),
			el("p", [attr("id", "counts")], [text_of(|m| "opened ${m.opened.to_str()}, confirmed ${m.confirmed.to_str()}, closed ${m.closed.to_str()}")]),
			el(
				"dialog",
				[
					attr("id", "confirm"),
					bool_of("open", |m| m.open),
					on("close", |_, m| { ..m, closed: m.closed + 1, open: False }),
				],
				[
					el("p", [attr("id", "prompt")], [text("Really delete everything?")]),
					el(
						"button",
						[
							attr("id", "yes"),
							on_click_with(
								|m, ctx| {
									ctx.close_modal!("#confirm")
									{ ..m, confirmed: m.confirmed + 1, open: False }
								},
							),
						],
						[text("Yes, delete")],
					),
					el("form", [attr("method", "dialog")], [el("button", [attr("id", "keep")], [text("Keep it")])]),
				],
			),
		],
	)

# Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
