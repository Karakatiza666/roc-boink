app [Model, main] {
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
	pf: platform "../../../platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Page

Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

# An each over a constant of the script (a list, a Dict, a Set) or of the module script renders.
expect {
	h = TestHost.start(view, { n: 0 })
	t = h.html()
	t.contains("<li>a</li><li>b</li>") and t.contains("<li>a0</li><li>b1</li>") and t.contains("<li>k1=v1</li><li>k2=v2</li>") and t.contains("<li>s1</li><li>s2</li>") and t.contains("<li>m1</li><li>m2</li>") and h.lawful()
}
