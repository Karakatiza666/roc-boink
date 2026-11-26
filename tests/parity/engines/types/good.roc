app [Model, init!, view] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
}

import html.Html exposing [el]
import html.Anim as CssAnim
import core.Anim
import core.View
import core.Ctx

# Step E3 (docs/ANIMATION_ENGINES.md 13.4): the type probe, good half. An app that imports both
# engines' `Anim` (core.Anim and html.Anim) names one of them with `as`; here html.Anim is
# `CssAnim`. Each attach function takes its own engine's value: `roc check` gives no error.
# bad.roc mixes them: `roc check` gives a type mismatch at each mixed call.
Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = el("div", [CssAnim.intro(CssAnim.fade({}).global()), CssAnim.animate(CssAnim.flip({})), Html.transition(Anim.fade({})), Anim.outro(Anim.fly({ y: 20 }))], [])
