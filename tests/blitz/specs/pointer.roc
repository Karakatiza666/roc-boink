app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import html.Html exposing [attr, el, on, text, text_of]
import core.View
import core.Ctx

# The app of tests/blitz/specs/pointer.scm (docs/BOINK_SPECS.md 6.3, SP3b): the host
# steps of the Blitz driver that take a spec locator (expect-rect, drag, wheel, bench
# wheel) and expect-title (the `boink-window` names the window). A box of a known size,
# a pad that counts its pointer moves, and a list that shows its scroll offset.
Model : { moves : U64, scrolled : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { moves: 0, scrolled: "none" }

view : View(Model)
view =
	el(
		"boink-window",
		[attr("title", "Pointer")],
		[
			el("div", [attr("id", "box"), attr("style", "width: 200px; height: 100px")], [text("box")]),
			el(
				"div",
				[attr("id", "pad"), attr("style", "width: 200px; height: 40px"), on("pointermove", |_, m| { ..m, moves: m.moves + 1 })],
				[text_of(|m| "moves ${m.moves.to_str()}")],
			),
			el(
				"div",
				[attr("id", "list"), attr("style", "width: 200px; height: 60px; overflow: auto"), on("scroll", |d, m| { ..m, scrolled: d })],
				[el("div", [attr("style", "height: 400px")], [text("long")])],
			),
			el("p", [attr("id", "scrolled")], [text_of(|m| "scroll ${m.scrolled}")]),
		],
	)
