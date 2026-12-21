app [Model, main] {
	pf: platform "../../../platforms/web/main.roc",
	core: "../../../packages/core/main.roc",
	html: "../../../packages/html/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import core.TestHost
import Doc
import Page

# The view value in a component (docs/RENDER_VALUE_DESIGN.md 5, G2): its read closure reads a
# prop, a bindable prop and a `{#match}` payload through `boink_step, boink_props`.
Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| start

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops

start : Model
start = { doc: Doc.make("Doc", ["one", "two"]), readme: Shown(Doc.make("Readme", ["r"])), clicks: 0, note: "n", other: 0 }

# The first render: the prop's view, the payload's view, the keyed one.
expect {
	h = TestHost.start(view, start)
	html = h.html()
	h.lawful() and html.contains("<article><h1>Doc</h1><p>one</p><p>two</p></article>") and html.contains("<article><h1>Readme</h1><p>r</p></article>") and html.contains("<em>n</em>")
}

# A write of a field that no value reads: the one DOM write is the text of the button.
expect {
	h = TestHost.start(view, start).fire(0, "")
	h.lawful() and h.writes() == 1
}

# A write of the payload's source: the case changes (a new branch, no value).
expect {
	h = TestHost.start(view, start).fire(1, "")
	h.lawful() and h.html().contains("<p>No README.</p>") and !h.html().contains("Readme")
}

# A write of the bindable prop `clicks` in the component: no value reads it.
expect {
	h = TestHost.start(view, start).fire(2, "")
	h.lawful() and h.writes() == 1 and h.html().contains("<button>1</button>")
}
