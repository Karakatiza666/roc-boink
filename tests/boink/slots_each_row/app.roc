app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Page

# Compile check of the goldens: a component with `{@render children()}` and a dynamic slot
# `row(it)` in one `{#each}`.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { rs: { items: ["a", "b"] } }

expect {
	h = TestHost.start(view, start)
	h.html().contains("<div class=\"rows\"><i class=\"c\">c</i><ul><li class=\"r\"><b class=\"x\">a</b></li><li class=\"r\"><b class=\"x\">b</b></li></ul></div>") and h.lawful()
}
