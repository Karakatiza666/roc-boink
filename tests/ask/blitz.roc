app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/blitz/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import Dial

Model : Dial.Model

main = App.{ init!, view, game: Dial.loop }

init! : Str, Ctx(Model) => Model
init! = |_, ctx| Dial.start!(ctx)

view : View(Model)
view = el("main", [], [el("canvas", [attr("data-gpu", "dial"), attr("style", "width: 320px; height: 180px; display: block")], []), el("p", [attr("id", "fault")], [text_of(|m| m.game.fault)])])
