app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, on_click_with, on_lock, on_pointer_down, text, text_of]
import ControlsPage

# tests/spec/specs/controls.scm on DVUI (ControlsPage.roc).
Model : ControlsPage.Model

main = App.{ init!, view, game: ControlsPage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| ControlsPage.init!(args, ctx)

# DVUI's tags, at the places of the web view (the facts have points in them).
view : View(Model)
view =
	el(
		"window",
		[attr("layout", "css")],
		[
			el("canvas", [attr("data-gpu", "pad"), attr("css", "position: absolute; left: 100px; top: 100px; width: 200px; height: 100px")], []),
			el("column", [attr("id", "spot"), attr("css", "position: absolute; left: 400px; top: 300px; width: 20px; height: 20px")], [el("label", [], [text("s")])]),
			el("column", [attr("id", "lock"), attr("css", "position: absolute; left: 100px; top: 220px; width: 40px; height: 20px"), on_pointer_down({ capture: Bool.False, lock: Bool.True, samples: Bool.False }, |_, m| m), on_lock(|_, m| m)], [el("label", [], [text("lock")])]),
			el("text_input", [attr("id", "field")], []),
			el("button", [attr("id", "keys")], [text("keys")]),
			el("button", [attr("id", "show"), on_click_with(|m, _| { ..m, shown: ControlsPage.line(m.game) })], [text("show")]),
			el("label", [attr("id", "shown")], [text_of(|m| m.shown)]),
		],
	)
