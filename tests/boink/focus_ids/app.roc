app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Focus

# Compile check of the goldens Focus.roc and Panel.roc (KT4): every focus call names an id
# that the template or its component has, so boink accepts the template. The focus moves
# in the browser; the test host runs pure handlers only.
Model : Focus.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Focus.init!(flags, ctx)

view : View(Model)
view = Focus.view

start : Model
start = { on: Bool.True, rows: [{ id: 1, name: "a" }, { id: 2, name: "b" }], panel: { n: 0 }, target: "name" }

expect {
	h = TestHost.start(view, start)
	html = h.html()
	html.contains("id=\"name\"") and html.contains("id=\"inner\"") and html.contains("id=\"snip\"") and h.lawful()
}
