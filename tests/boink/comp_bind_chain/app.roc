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

# Binds passed down a chain of components: 4 deep (First, Second, Third, Leaf or Item) and
# 3 deep (Second, Third, Leaf or Item). scripts/boink-test.sh runs `roc check` and `roc test`.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

start : Model
start = { a: 1, xs: [{ n: 10 }], b: 2, ys: [{ n: 20 }] }

# One handler writes both binds through 4 components.
expect {
	h = TestHost.start(view, start).fire_on(".four button.leaf", 0, "click", "")
	h.model() == { a: 2, xs: [{ n: 10 }, { n: 2 }], b: 2, ys: [{ n: 20 }] } and h.lawful()
}

# And through 3.
expect {
	h = TestHost.start(view, start).fire_on(".three button.leaf", 0, "click", "")
	h.model() == { a: 1, xs: [{ n: 10 }], b: 3, ys: [{ n: 20 }, { n: 3 }] } and h.lawful()
}

# A write of an item reaches the page's list, through 4 components and through 3.
expect {
	h = TestHost.start(view, start)
		.fire_on(".four button.item", 0, "click", "")
		.fire_on(".three button.item", 0, "click", "")
	h.model() == { a: 1, xs: [{ n: 110 }], b: 2, ys: [{ n: 120 }] } and h.lawful()
}
