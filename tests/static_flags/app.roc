app [Model, main] {
	core: "../../packages/core/main.roc",
	html: "../../packages/html/main.roc",
	pf: platform "../../platforms/web/main.roc",
}

import core.App
import html.Html exposing [attr, el, text_of]
import core.View
import core.Ctx

# An app with no routes, built by scripts/static-web.sh for tests/e2e/static_site.mjs: it shows the
# flags of its mount, which a restart after a trap has to give again.
Model : { flags : Str }

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| { flags: flags }

view : View(Model)
view = el("pre", [attr("id", "flags")], [text_of(|m| m.flags)])
