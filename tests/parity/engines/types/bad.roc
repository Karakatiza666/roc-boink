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

# Step E3 (docs/ANIMATION_ENGINES.md 13.4): the type probe, bad half. An app that imports both
# engines' `Anim` (core.Anim and html.Anim) names one of them with `as`; here html.Anim is
# `CssAnim`. Each call in `view` passes one engine's value to the other engine: `roc check`
# gives 3 type mismatches (core.Anim against html.Anim), one at each argument.
Model : {}

init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| {}

view : View(Model)
view = el("div", [CssAnim.intro(Anim.fade({})), Anim.outro(CssAnim.fly({ y: 20 })), Html.transition(CssAnim.fade({}))], [])
