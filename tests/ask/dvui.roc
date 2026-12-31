app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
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
view = el("window", [attr("title", "Dial"), attr("size", "400 260")], [el("canvas", [attr("data-gpu", "dial"), attr("width", "320"), attr("height", "180")], []), el("label", [attr("id", "fault")], [text_of(|m| m.game.fault)])])
