app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import html.Html exposing [attr, el, text, text_of, on_click, show]
import core.View
import core.Ctx
import html.Anim

# Step A4, the Blitz half (docs/ANIMATION_DESIGN.md 8.3): the parts of a leave that the
# shared dialog test (tests/parity/dialog) does not reach; leave.txt.
#
# - `#pa`: a 200 ms fade, and an infinite animation under it while it leaves (`#spin`):
#   the leave ends after the fade, as the infinite one does not count (Blitz patch 0052).
# - `#pb`: a paused animation while it leaves: the leave ends at the 10 s guard.
# - `#pg`: a part with no mark of its own; the element of a part in it has a spec that
#   ends in `global`, so `#pg` leaves and that element plays.
# - `#outer` counts the `transitionend` events that reach it: the events of a leaving
#   block reach no handler (it is inert), so a leave adds none.
Model : { a : Bool, b : Bool, g : Bool, ends : U64 }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { a: Bool.False, b: Bool.False, g: Bool.False, ends: 0 }

css : Str
css =
	\\body { margin: 0; background: rgb(255, 255, 255); }
	\\#pa, #gin { width: 100px; height: 20px; background: rgb(0, 0, 255); opacity: 1; transition: opacity 200ms linear; }
	\\#pa[data-closed], #gin[data-closed] { opacity: 0; }
	\\#spin { width: 10px; height: 10px; background: rgb(0, 0, 0); }
	\\#pa[data-leave] #spin { animation: spin 1s linear infinite; }
	\\#pb { width: 100px; height: 20px; background: rgb(0, 128, 0); }
	\\#pb[data-leave] { animation: hold 1s linear paused; }
	\\@keyframes spin { to { transform: rotate(360deg); } }
	\\@keyframes hold { from { opacity: 1; } to { opacity: 0; } }

view : View(Model)
view =
	el(
		"div",
		[],
		[
			el("style", [], [text(css)]),
			el("button", [attr("id", "a"), on_click(|m| { ..m, a: !m.a })], [text("a")]),
			el("button", [attr("id", "b"), on_click(|m| { ..m, b: !m.b })], [text("b")]),
			el("button", [attr("id", "g"), on_click(|m| { ..m, g: !m.g })], [text("g")]),
			el("p", [attr("id", "ends")], [text_of(|m| m.ends.to_str())]),
			el(
				"div",
				[attr("id", "outer"), Html.on("transitionend", |_, m| { ..m, ends: m.ends + 1 })],
				[
					show(|m| m.a, el("div", [attr("id", "pa"), Html.transition(Anim.css({}))], [el("div", [attr("id", "spin")], [])])),
					show(|m| m.b, el("div", [attr("id", "pb"), Html.outro(Anim.css({}))], [])),
					show(
						|m| m.g,
						el("div", [attr("id", "pg")], [show(|_| Bool.True, el("div", [attr("id", "gin"), attr("data-boink-t", "css global")], []))]),
					),
				],
			),
		],
	)
