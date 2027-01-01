app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, on, text, text_of]

# Controls over the canvas of a game (tests/blitz/specs/hud.scm): a layer with `pointer-events: none` over the canvas, and a
# panel and a button in it that take the pointer.
Model : { game : U64, panel : U64, taps : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { game: 0, panel: 0, taps: 0 }

css : Str
css =
	\\.game { position: relative; width: 300px; height: 200px; }
	\\.game canvas { width: 300px; height: 200px; display: block; }
	\\.layer { position: absolute; inset: 0; pointer-events: none; }
	\\.layer div { position: absolute; top: 0; left: 0; width: 300px; height: 40px; pointer-events: auto; background: rgba(0, 0, 0, 0.5); }
	\\.layer button { position: absolute; right: 8px; bottom: 8px; pointer-events: auto; }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el(
				"div",
				[attr("class", "game")],
				[
					el("canvas", [attr("id", "pic"), attr("data-gpu", "pic"), on("pointerdown", |_, m| { ..m, game: m.game + 1 })], []),
					el(
						"div",
						[attr("class", "layer")],
						[
							el("div", [attr("id", "panel"), on("pointerdown", |_, m| { ..m, panel: m.panel + 1 })], []),
							el("button", [attr("id", "jump"), on("click", |_, m| { ..m, taps: m.taps + 1 })], [text("Jump")]),
						],
					),
				],
			),
			el("p", [attr("id", "seen")], [text_of(|m| "game ${m.game.to_str()} panel ${m.panel.to_str()} taps ${m.taps.to_str()}")]),
		],
	)
