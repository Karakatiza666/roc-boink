app [Model, main] {
	core: "../../../../packages/core/main.roc",
	html: "../../../../packages/html/main.roc",
	pf: platform "../../../../platforms/web/main.roc",
	shared: "shared/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Lens
import core.Router
import html.Html exposing [attr, el, on_click, text_of]
import Routes

# `Routes.Model` inside a record of the app, so `init!` starts the router itself. The routes and
# `shared/` are those of ../routed (tests/e2e/dev_keep_web.mjs).
Model : { routes : Routes.Model, shell : I64 }

main = App.{ init!, view }

routes : Lens(Model, Routes.Model)
routes = Lens.new(|m| m.routes, |m, r| { ..m, routes: r(m.routes) })

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| {
	Router.start!(ctx, { base: "/", transitions: Bool.False, urls: Path })
	{ routes: Routes.start(flags), shell: 0 }
}

view : View(Model)
view = el(
	"div",
	[],
	[
		el("button", [attr("id", "shell"), on_click(|m| { ..m, shell: m.shell + 1 })], [text_of(|m| m.shell.to_str())]),
		Html.focus(routes, Routes.view),
	],
)
