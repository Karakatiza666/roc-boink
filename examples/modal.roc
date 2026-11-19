app [Model, init!, view] {
	pf: platform "../platforms/shpadoinkle/main.roc",
	core: "../packages/core/main.roc",
	html: "../packages/html/main.roc",
}

import html.Html exposing [attr, bool_of, el, on_click_with, text, text_of]
import core.View
import core.Ctx

# The Joy modal example (reference/joy/examples/modal.roc) on the block host.
# `show_modal!` and `close_modal!` drive the `<dialog>`. The model also keeps
# the `open` state, so the static render has the same `open` attribute as the
# live DOM (the render law).
Model : { opened : U64, confirmed : U64, open : Bool }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { opened: 0, confirmed: 0, open: Bool.False }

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
							{ ..m, opened: m.opened + 1, open: Bool.True }
						},
					),
				],
				[text("Delete everything")],
			),
			el("p", [attr("id", "counts")], [text_of(|m| "opened ${m.opened.to_str()}, confirmed ${m.confirmed.to_str()}")]),
			el(
				"dialog",
				[attr("id", "confirm"), bool_of("open", |m| m.open)],
				[
					el("p", [attr("id", "prompt")], [text("Really delete everything?")]),
					el(
						"button",
						[
							attr("id", "yes"),
							on_click_with(
								|m, ctx| {
									ctx.close_modal!("#confirm")
									{ ..m, confirmed: m.confirmed + 1, open: Bool.False }
								},
							),
						],
						[text("Yes, delete")],
					),
					el(
						"button",
						[
							attr("id", "keep"),
							on_click_with(
								|m, ctx| {
									ctx.close_modal!("#confirm")
									{ ..m, open: Bool.False }
								},
							),
						],
						[text("Keep it")],
					),
				],
			),
		],
	)
