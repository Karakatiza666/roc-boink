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

# Compile check of the goldens Page.roc and Num.roc (F4): the number literals of the
# component Num have no type suffix, and each one takes the type of the state field it
# meets. The tables of a component state the type of their scope, so `roc check` passes.
Model : Page.Model

main = App.{ init!, view }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

start : Model
start = { n: 7, num: { c: 0, d: 0, xs: ["a", "b"], rows: [{ id: 1, n: 4 }], p: { q: 250 } } }

# The holes: a literal beside a U64, an I32 and a prop.
expect {
	h = TestHost.start(view, start)
	t = h.html()
	t.contains("<button class=\"inc\">1</button>")
	and t.contains("<button class=\"two\">-1</button>")
	and t.contains("<button class=\"st\">8</button>")
	and t.contains("<i class=\"row\">7</i>")
	and h.lawful()
}

# The writes: each literal has the type of its field.
expect {
	h = TestHost.start(view, start)
		.fire_on("button.inc", 0, "click", "")
		.fire_on("button.two", 0, "click", "")
		.fire_on("button.cut", 0, "click", "")
		.fire_on("button.q", 0, "click", "")
		.fire_on("i.row", 0, "click", "")
	t = h.html()
	t.contains("<button class=\"inc\">3</button>")
	and t.contains("<button class=\"two\">4</button>")
	and t.contains("<button class=\"cut\">1</button>")
	and t.contains("<button class=\"q\">252</button>")
	and t.contains("<i class=\"row\">8</i>")
	and h.lawful()
}

# A write from a prop and a literal, then a literal under an `if`, and an item write.
expect {
	h = TestHost.start(view, start)
		.fire_on("button.st", 0, "click", "")
		.fire_on("u.zero", 0, "click", "")
	big = h.html().contains("<b class=\"big\">big</b>") and h.html().contains("<button class=\"inc\">9</button>") and h.html().contains("<i class=\"row\">3</i>")
	h2 = h.fire_on("button.top", 0, "click", "")
	big and h2.html().contains("<button class=\"inc\">1</button>") and !(h2.html().contains("class=\"big\"")) and h2.lawful()
}
