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

Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

# A literal `Bool` in an attribute or in `{#if}` gives its constant text (roc check has no warning).
expect {
	h = TestHost.start(view, { n: 0 })
	t = h.html()
	t.contains("aria-busy=\"true\"") and t.contains("aria-pressed=\"false\"") and t.contains("aria-expanded=\"true\"") and t.contains("disabled") and t.contains("class=\"on\"") and !t.contains("hidden=") and !t.contains(" hidden") and t.contains("<p>yes</p>") and !t.contains("<p>no</p>") and !t.contains("<p>a</p>") and t.contains("<p>b</p>") and !t.contains("<p>c</p>") and !t.contains("<p>hidden</p>") and t.contains("<p>shown</p>") and h.lawful()
}
