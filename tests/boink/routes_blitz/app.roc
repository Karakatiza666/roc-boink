app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/blitz/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Route
import Routes

# RT5: a routed app on the Blitz platform. The host passes the app's arguments, one a line, so
# the first model reads `--route=URL` (`/` with none) where the web reads the URL and the history
# index. A desktop app has the host's history from there on: `Router.start(url, 0)`.
Model : Routes.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Routes.init!(flags, ctx)

view : View(Model)
view = Routes.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Routes.ops

expect Route.href(About) == "/about" and Route.href(Id({ id: 3 })) == "/3"
expect Routes.start("").route == Index and Routes.start("--x\n--route=/about?q=1").route == About
expect Routes.start("--route=/3").nav.url == "/3" and Routes.start("--route=/3").nav.at == 0

expect {
	h = TestHost.start(view, Routes.start("--x"))
	h.html().contains("<a id=\"about\" href=\"/about\">About</a>") and h.lawful()
}
