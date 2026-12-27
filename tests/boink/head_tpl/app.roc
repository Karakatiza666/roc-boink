app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import html.Html
import Heads

# Compile check of the golden Heads.roc: the head tags of the root, of a block, of an each and of
# a component that is head tags only. A page prints none of them.
Model : Heads.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Heads.init!(flags, ctx)

view : View(Model)
view = Heads.view

start : Model
start = { extra: Bool.False, name: "a", tags: ["x", "y"] }

expect Html.render(view, start) == "<main><!--boink:each--><!--/boink:each--><p>a</p></main>"
expect Html.head_of(view, start) == "<meta name=\"description\" content=\"The layout's\" data-boink-head>\n<link rel=\"canonical\" href=\"/a\" data-boink-head>\n<meta property=\"tag:x\" content=\"x\" data-boink-head>\n<meta property=\"tag:y\" content=\"y\" data-boink-head>\n<meta property=\"og:title\" content=\"a\" data-boink-head>\n"
expect Html.head_of(view, { ..start, extra: Bool.True, tags: [] }) == "<link rel=\"canonical\" href=\"/a\" data-boink-head>\n<meta name=\"description\" content=\"a\" data-boink-head>\n<meta property=\"og:title\" content=\"a\" data-boink-head>\n"
expect TestHost.start(view, start).write(|m| { ..m, extra: Bool.True }).lawful()
