app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [el]
import html.Anim
import Tween
import core.View
import core.Ctx

# Step E3 (docs/ANIMATION_ENGINES.md 13.4), on two engines since E6: the type probe, bad half.
# Each call in `view` passes one engine's value to the other engine (`html.Anim` and `Tween`,
# Tween.roc): `roc check` gives 3 type mismatches, one at each argument.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = el("div", [Anim.intro(Tween.fade({})), Tween.intro(Anim.fly({ y: 20 })), Html.transition(Tween.fade({}))], [])
