app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, bool_of, el, on, on_click, on_click_with, show, text, text_of]
import core.View
import core.Ctx

# DF6: modal dialogs (tests/parity/specs/modal_dialog.scm), one app on the web and Blitz hosts.
# `#page` holds the page and the dialogs, so a click at its centre (above the dialogs) is a
# click on the backdrop. `#d` logs its `cancel` and `close` events; `#e` opens over it; `#t`
# holds one field (Tab stays in it); `#flag` is hidden while `#d` matches `:modal`.
# `#after` counts its focus events: Tab never reaches it while a modal is open. With `#hold`,
# a key subscription prevents Escape, so no `cancel` comes. Each dialog's `open` is in the
# model, so the static render has the live DOM's `open` (the render law). `#j` is the JFP
# probe's dialog (tests/parity/specs/modal_jfp.scm).
Model : { log : Str, d : Bool, e : Bool, t : Bool, j : Bool, under : U64, after : U64, hold : Bool }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { log: "", d: Bool.False, e: Bool.False, t: Bool.False, j: Bool.False, under: 0, after: 0, hold: Bool.False }

add : Model, Str -> Model
add = |m, entry| { ..m, log: if (m.log == "") entry else "${m.log} ${entry}" }

button = |id, label, attrs| el("button", [attr("id", id)].concat(attrs), [text(label)])

view : View(Model)
view =
	el(
		"main",
		[],
		[
			el("style", [], [text("#d:modal ~ #flag { display: none } #page { height: 120px }")]),
			el(
				"div",
				[attr("id", "page")],
				[
					el("button", [attr("id", "after"), on("focus", |v, m| if (v == "false") m else { ..m, after: m.after + 1 })], [text("after")]),
					button(
						"open",
						"open",
						[
							on_click_with(
								|m, ctx| {
									ctx.show_modal!("#d")
									add({ ..m, d: Bool.True }, "open")
								},
							),
						],
					),
					button(
						"opent",
						"open t",
						[
							on_click_with(
								|m, ctx| {
									ctx.show_modal!("#t")
									{ ..m, t: Bool.True }
								},
							),
						],
					),
					el("button", [attr("id", "under"), on_click(|m| { ..m, under: m.under + 1 })], [text_of(|m| "under ${m.under.to_str()}")]),
					button("hold", "hold", [on_click(|m| { ..m, hold: Bool.True })]),
					el("p", [attr("id", "log")], [text_of(|m| if (m.log == "") "none" else m.log)]),
					el("p", [attr("id", "pagefocus")], [text_of(|m| "after focus ${m.after.to_str()}")]),
					el(
						"dialog",
						[
							attr("id", "d"),
							bool_of("open", |m| m.d),
							on("cancel", |_, m| add(m, "cancel")),
							on("close", |_, m| add({ ..m, d: Bool.False }, "close")),
						],
						[
							el("p", [attr("id", "dp")], [text("Delete everything?")]),
							button(
								"closed",
								"close",
								[
									on_click_with(
										|m, ctx| {
											ctx.close_modal!("#d")
											{ ..m, d: Bool.False }
										},
									),
								],
							),
							button(
								"open2",
								"more",
								[
									on_click_with(
										|m, ctx| {
											ctx.show_modal!("#e")
											{ ..m, e: Bool.True }
										},
									),
								],
							),
							el("form", [attr("method", "dialog")], [el("button", [attr("id", "keep")], [text("keep")])]),
						],
					),
					el("p", [attr("id", "flag")], [text("no modal")]),
					el(
						"dialog",
						[attr("id", "e"), bool_of("open", |m| m.e), on("close", |_, m| { ..m, e: Bool.False })],
						[button("y1", "y1", []), button("y2", "y2", [attr("autofocus", "")])],
					),
					button(
						"openj",
						"open j",
						[
							on_click_with(
								|m, ctx| {
									ctx.show_modal!("#j")
									{ ..m, j: Bool.True }
								},
							),
						],
					),
					el("dialog", [attr("id", "j"), bool_of("open", |m| m.j), on("close", |_, m| { ..m, j: Bool.False })], [button("closej", "close", [])]),
					el(
						"dialog",
						[attr("id", "t"), bool_of("open", |m| m.t), on("close", |_, m| { ..m, t: Bool.False })],
						[el("input", [attr("id", "ti")], [])],
					),
				],
			),
			show(|m| m.hold, Html.keyboard("keydown", ["Escape"], Bool.True, |_, m| add(m, "held"))),
		],
	)
