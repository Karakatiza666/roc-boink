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

# Step E3 (docs/ANIMATION_ENGINES.md 13.4), on two engines since E6: the type probe, good half.
# `html.Anim` (the CSS engine) and `Tween` (Tween.roc, a stand-in for a second engine) are
# distinct nominal types. Each attach function takes its own engine's value: `roc check` gives
# no error. bad.roc mixes them: `roc check` gives a type mismatch at each mixed call.
Model : {}

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = el("div", [Anim.intro(Anim.fade({}).global()), Anim.animate(Anim.flip({})), Html.transition(Anim.fade({})), Tween.intro(Tween.fade({}))], [])
