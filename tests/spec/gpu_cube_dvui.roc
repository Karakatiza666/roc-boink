app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import CubePage

# tests/spec/specs/gpu_cube.scm on DVUI (CubePage.roc).
Model : CubePage.Model

main = App.{ init!, view, game: CubePage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| CubePage.init!(args, ctx)

# DVUI's tags; the ids, handlers and holes of the web view.
view : View(Model)
view =
	el(
		"column",
		[],
		[
			CubePage.button(
				"start",
				|m, ctx| {
					ctx.run!(|io| CubePage.run!(io, CubePage.canvas!))
					m
				},
			),
			CubePage.button(
				"picture",
				|m, ctx| {
					ctx.run!(|io| CubePage.run!(io, CubePage.picture!))
					m
				},
			),
			CubePage.button("omit", |m, _| { ..m, game: { ..m.game, omit: Bool.True } }),
			CubePage.button("pause", |m, _| { ..m, game: { ..m.game, paused: Bool.True } }),
			CubePage.button("resume", |m, _| { ..m, game: { ..m.game, paused: Bool.False } }),
			el("canvas", [attr("data-gpu", "board")], []),
			CubePage.number("game.frames", |m| "frames ${m.game.frames.to_str()} "),
			CubePage.number("game.shown", |m| "angle ${m.game.shown.to_str()} "),
			CubePage.number("game.key_frame", |m| "key ${m.game.key_frame.to_str()} "),
			CubePage.number("game.center", |m| "center ${m.game.center.to_str()} "),
			CubePage.number("game.reads", |m| "reads ${m.game.reads.to_str()} "),
			CubePage.number("game.skipped", |m| "skipped ${m.game.skipped.to_str()} "),
			CubePage.number("game.invalid", |m| "invalid ${m.game.invalid.to_str()}"),
			el("label", [attr("id", "seen")], [Html.scope("game.center game.reads", text_of(|m| CubePage.pixel_text(m.game)))]),
			el("label", [attr("id", "state")], [Html.scope("game.paused", text_of(|m| if (m.game.paused) "paused" else "running"))]),
			el("label", [attr("id", "note")], [Html.scope("note", text_of(|m| m.note))]),
		],
	)
