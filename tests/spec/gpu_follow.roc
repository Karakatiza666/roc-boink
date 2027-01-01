app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import core.Ctx
import FollowPage

# tests/spec/specs/gpu_follow.scm on web and Blitz (FollowPage.roc).
Model : FollowPage.Model

main = App.{ init!, view: FollowPage.view, game: FollowPage.game }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| FollowPage.init!(args, ctx)
