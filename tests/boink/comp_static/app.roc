app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.TestHost
import Parent

# Compile check of the goldens Parent.roc and Page.roc (PL2: a component with no bindable
# props, as a markdown page; its view has no unused parameter, so roc check gives no warning),
# and expects on the test host (scripts/boink-test.sh runs `roc check` and `roc test`).
Model : Parent.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Parent.init!(flags, ctx)

view : View(Model)
view = Parent.view

# The page's markup and the title of its module.
expect {
	h = TestHost.start(view, { n: 0 })
	t = h.html()
	t.contains("<h1 id=\"static\">Static</h1>") and t.contains("<p class=\"title\">Static</p>") and h.lawful()
}
