app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import PassPage
import RenderPage

# tests/spec/specs/gpu_pass.scm on DVUI (PassPage.roc).
Model : PassPage.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| RenderPage.init!(args, ctx)

view : View(Model)
view = el("column", [], PassPage.buttons.concat([el("canvas", [attr("data-gpu", "board")], []), el("label", [attr("id", "log")], [text_of(PassPage.log)])]))
