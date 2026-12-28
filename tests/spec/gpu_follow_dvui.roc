app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/dvui/main.roc",
}

import core.App
import core.Ctx
import core.View
import html.Html exposing [attr, el, text_of]
import FollowPage

# tests/spec/specs/gpu_follow.scm on DVUI (FollowPage.roc).
Model : FollowPage.Model

main = App.{ init!, view, game: FollowPage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| FollowPage.init!(args, ctx)

view : View(Model)
view = el("column", [], FollowPage.buttons.concat([el("canvas", [attr("data-gpu", "board")], []), el("label", [attr("id", "seen")], [text_of(FollowPage.seen)])]))
